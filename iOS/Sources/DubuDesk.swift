import SwiftUI
import UniformTypeIdentifiers

enum DubuTask:String,CaseIterable,Identifiable {
    case notice="공지 세 줄 요약", reply="답장 다듬기", price="묶음 가격 비교"
    var id:String { "dubu."+icon }
    var icon:String {
        switch self {case .notice:return "doc.text.viewfinder";case .reply:return "bubble.left.and.text.bubble.right";case .price:return "basket"}
    }
    var hint:String {
        switch self {
        case .notice:return "사진이나 글에서 중요한 문장만 골라요"
        case .reply:return "전하고 싶은 말을 자연스럽게 바꿔요"
        case .price:return "배송비까지 더해 한 개당 가격을 비교해요"
        }
    }
}

struct BundleQuote {
    let total:Int, count:Int
    init?(_ fields:[String]) {
        guard fields.count==3 else{return nil}
        let numbers=fields.compactMap { s -> Int? in
            guard s.range(of:#"^(?:[0-9]{1,9}|[0-9]{1,3}(?:,[0-9]{3}){1,2})$"#,options:.regularExpression) != nil else{return nil}
            return Int(s.replacingOccurrences(of:",",with:""))
        }
        guard numbers.count==3,numbers[0]>0,numbers[1]>0,numbers[1]<=99999 else{return nil}
        total=numbers[0]+numbers[2];count=numbers[1]
    }
    var unit:Double { Double(total)/Double(count) }
    func line(_ name:String)->String {
        let cost=unit.formatted(.number.precision(.fractionLength(0...2)))
        return "\(name)   \(total.formatted())원 ÷ \(count)개 = \(cost)원"
    }
    static func compare(_ a:BundleQuote,_ b:BundleQuote)->String {
        let delta=a.total*b.count-b.total*a.count
        if delta==0{return "한 개당 가격이 같아요"}
        let gap=abs(a.unit-b.unit)
        let amount=gap<0.01 ? "0.01원 미만" : gap.formatted(.number.precision(.fractionLength(0...2)))+"원"
        return (delta<0 ? "A":"B")+"가 한 개당 "+amount+" 저렴해요"
    }
}

struct DubuDesk:View {
    let kind:DubuTask
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var phase
    @State private var input=""
    @State private var prices=[["","","0"],["","","0"]]
    @State private var tone="정중하게"
    @State private var answer=""
    @State private var issue=""
    @State private var requestID=UUID()
    @State private var report=""
    @State private var progress=""
    @State private var picking=false
    @State private var job:Task<Void,Never>?
    @FocusState private var focus:Bool
    var body:some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:18) {
                        HStack {
                            Portrait(pet:Friend.allCases[0],width:60)
                            VStack(alignment:.leading,spacing:5){
                                Text(kind.rawValue).font(.title2.bold())
                                Text(kind.hint).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Group {
                            if kind == .price { offers } else { writing }
                            Button(kind == .notice ? "예시 이미지 읽기" : "예시 넣기",systemImage:"wand.and.stars"){example()}
                                .frame(minHeight:44).accessibilityIdentifier("sample")
                        }.disabled(job != nil)
                        Button {
                            focus=false
                            if job != nil {cancel()} else {run()}
                        } label:{
                            Text(job != nil ? "중지" : kind == .price ? "단가 비교하기" : kind == .notice ? "핵심 뽑기" : "답장 만들기")
                                .bold().frame(maxWidth:.infinity,minHeight:50)
                                .foregroundStyle(.white).background(Color.clay,in:RoundedRectangle(cornerRadius:16))
                        }.accessibilityIdentifier("execute")
                        if job != nil {ProgressView(progress.isEmpty ? "아이폰에서 처리 중…" : progress)}
                        if !issue.isEmpty {Text(issue).foregroundStyle(Color.clay).accessibilityIdentifier("problem")}
                        if !answer.isEmpty {
                            VStack(alignment:.leading,spacing:12){
                                Label(kind == .notice ? "원문에서 뽑은 핵심" : kind == .reply ? "카나나 초안 · 전송 전 확인" : "배송비 포함",systemImage:"checkmark.circle.fill")
                                    .font(.subheadline.bold()).foregroundStyle(Color.clay)
                                Text(answer).lineSpacing(5).textSelection(.enabled).accessibilityIdentifier("result")
                                if kind == .reply {
                                    Text(report).font(.caption.monospacedDigit()).foregroundStyle(.secondary).accessibilityIdentifier("modelEvidence")
                                }
                                if kind == .reply {Text("문장을 길게 눌러 복사하세요. 자동으로 보내지 않아요.").font(.caption).foregroundStyle(.secondary)}
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(18).background(.white,in:RoundedRectangle(cornerRadius:20))
                        }
                        Color.clear.frame(height:4).id("bottom")
                    }.padding(20)
                }.scrollDismissesKeyboard(.interactively)
                .onChange(of:answer+issue){_,value in if !value.isEmpty {withAnimation{proxy.scrollTo("bottom",anchor:.bottom)}}}
            }
            .background(Color.paper).navigationTitle("두부 AI").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading){Button("닫기"){cancel();dismiss()}.accessibilityIdentifier("closeTool")}
                ToolbarItem(placement:.topBarTrailing){Button("비우기"){focus=false;reset();input="";prices=[["","","0"],["","","0"]]}.disabled(job != nil)}
                ToolbarItemGroup(placement:.keyboard){Spacer();Button("완료"){focus=false}}
            }
        }.tint(.clay).foregroundStyle(Color.ink).preferredColorScheme(.light)
        .task(priority:.utility){if kind == .reply {await Brain.shared.prepareForTyping()}}
        .onChange(of:input){reset()}.onChange(of:tone){reset()}.onChange(of:prices){reset()}
        .onDisappear{cancel()}.onChange(of:phase){_,state in if state == .background {cancel()}}
        .fileImporter(isPresented:$picking,allowedContentTypes:[.image,.pdf,.plainText]){result in
            switch result {
            case .success(let url):load(url)
            case .failure(let error):issue=error.localizedDescription
            }
        }
    }
    var writing:some View {
        VStack(alignment:.leading,spacing:12) {
            if kind == .notice {
                Button("사진 · PDF · 텍스트 파일 열기",systemImage:"doc.badge.plus"){focus=false;picking=true}.frame(minHeight:44)
                Text("파일 앱에서 선택 · PDF는 처음 3쪽까지").font(.caption)
            } else {
                Picker("말투",selection:$tone){ForEach(["정중하게","다정하게","간결하게"],id:\.self){Text($0)}}.pickerStyle(.segmented)
            }
            TextField(kind == .notice ? "공지 내용을 붙여 넣으세요" : "전하고 싶은 내용을 적으세요",text:$input,axis:.vertical)
                .lineLimit(4...9).focused($focus).padding().background(.white,in:RoundedRectangle(cornerRadius:16)).accessibilityIdentifier("sourceText")
        }
    }
    var offers:some View {
        VStack(alignment:.leading,spacing:12){
            Text("같은 용량의 상품 두 가지를 입력하세요.").font(.footnote)
            ForEach(0..<2,id:\.self){i in
                VStack(alignment:.leading){
                    Text(i==0 ? "상품 A" : "상품 B").font(.headline)
                    HStack{
                        ForEach(0..<3,id:\.self){j in
                            VStack(alignment:.leading){
                                Text(["묶음값(원)","수량(개)","배송비(원)"][j]).font(.caption)
                                TextField("입력",text:$prices[i][j]).keyboardType(.numberPad).focused($focus)
                                    .frame(minHeight:44).padding(.horizontal,6).background(Color.paper,in:RoundedRectangle(cornerRadius:8))
                                    .accessibilityIdentifier("offer-\(i)-\(j)")
                            }.frame(maxWidth:.infinity)
                        }
                    }
                }.padding(14).background(.white,in:RoundedRectangle(cornerRadius:16))
            }
        }
    }
    func example(){
        focus=false;reset()
        switch kind {
        case .notice:
            let lines=["안녕하세요.","봄 소풍은 4월 18일 오전 9시에 출발합니다.","장소는 서울숲입니다.","도시락과 물은 필수입니다.","즐거운 하루 보내세요."]
            let format=UIGraphicsImageRendererFormat()
            format.scale=1
            let size=CGSize(width:1200,height:570)
            let png=UIGraphicsImageRenderer(size:size,format:format).pngData { c in
                UIColor.white.setFill()
                c.fill(CGRect(origin:.zero,size:size))
                for (i,line) in lines.enumerated(){
                    (line as NSString).draw(at:CGPoint(x:46,y:50+i*98),withAttributes:[.font:UIFont.systemFont(ofSize:48),.foregroundColor:UIColor.black])
                }
            }
            job=Task { @MainActor in
                defer {job=nil}
                do{
                    let text=try await DubuReader.shared.image(png)
                    try Task.checkCancellation()
                    input=text
                }catch{if !Task.isCancelled {issue=error.localizedDescription}}
            }
        case .reply:input="오늘 회의에 10분 늦을 것 같아. 미안해."
        case .price:prices=[["12000","20","3000"],["16800","24","0"]]
        }
    }
    func reset(){answer="";issue="";report="";progress=""}
    func cancel(){job?.cancel()}
    func load(_ url:URL){
        guard job==nil else{return}
        reset()
        job=Task { @MainActor in
            defer{job=nil}
            do {
                let text=try await DubuReader.shared.read(url)
                try Task.checkCancellation()
                input=text
            } catch {if !Task.isCancelled {issue=error.localizedDescription}}
        }
    }
    func run(){
        reset()
        if kind == .price {
            guard let a=BundleQuote(prices[0]),let b=BundleQuote(prices[1]) else {issue="묶음값과 수량은 양수, 배송비는 0 이상으로 입력하세요. 수량은 최대 99,999개, 금액은 9자리까지예요.";return}
            answer=[BundleQuote.compare(a,b),"",a.line("A"),b.line("B")].joined(separator:"\n")
            return
        }
        do {
            try SharedItem.validate(input)
            if kind == .notice {answer=try Highlights.pick(input).map{"• "+$0}.joined(separator:"\n\n");return}
        }catch{issue=error.localizedDescription;return}
        let prompt=ReplyReview.prompt(input.clean,tone:tone)
        job=Task(priority:.userInitiated) { @MainActor in
            let tapped=ProcessInfo.processInfo.systemUptime
            defer{job=nil;progress=""}
            do {
                let state=try await Brain.shared.read()
                guard state.hasQ8 || state.active["chat"] != nil else {issue="설정에서 8비트 모델 받기를 눌러 주세요.";return}
                let deadline=ProcessInfo.processInfo.systemUptime+60
                while ProcessInfo.processInfo.thermalState.rawValue>=2 {
                    guard ProcessInfo.processInfo.systemUptime<deadline else {throw BenchError.overheated}
                    progress="열 보호 중 · 식으면 자동으로 시작해요"
                    try await Task.sleep(for:.seconds(2))
                }
                progress="카나나가 아이폰에서 작성 중이에요"
                let request=UUID()
                requestID=request
                defer {requestID=UUID()}
                let result=try await Brain.shared.draft(prompt) {
                    Task { @MainActor in
                        if requestID==request { progress="첫 토큰 생성 · 답장을 이어 쓰고 있어요" }
                    }
                }
                try Task.checkCancellation()
                let clean=result.text
                guard ReplyReview.numbers(clean)==ReplyReview.numbers(input) else {issue="초안의 숫자가 원문과 달라요. 내용을 나누어 다시 입력해 주세요.";return}
                guard !clean.contains("입력:"), !clean.contains("출력:"), tone != "정중하게" || ReplyReview.isPolite(clean) else {
                    issue="요청한 말투를 확인하기 어려워 초안을 보류했어요. 문장을 짧게 바꿔 보세요.";return
                }
                let levels=["정상","다소 높음","높음","매우 높음"]
                report="직접 생성 · \(result.precision)비트 · \(result.tokens)토큰 · "+String(format:"%.1f초",ProcessInfo.processInfo.systemUptime-tapped)
                if CommandLine.arguments.contains("--dubu-tools") {
                    report+=" · 열 "+levels[min(result.startHeat,3)]+" → "+levels[min(result.endHeat,3)]
                }
                answer=clean
            }catch BenchError.overheated {
                if !Task.isCancelled {issue="열 보호로 생성을 멈췄어요. 아이폰이 식은 뒤 다시 시도하세요."}
            }
            catch BenchError.badCase {issue="글을 조금 줄여 주세요."}
            catch {if !Task.isCancelled {issue="답장을 만들지 못했어요. 대화 모델 상태를 확인해 주세요."}}
        }
    }
}

struct DubuCards:View {
    @Binding var dubuTask:DubuTask?
    var body:some View {
            VStack(spacing:2) {
                ForEach(DubuTask.allCases){k in
                    Button {dubuTask=k} label:{
                        HStack(spacing:12) {
                            Image(systemName:k.icon).frame(width:30).foregroundStyle(Color.clay)
                            VStack(alignment:.leading,spacing:2) {
                                Text(k.rawValue).font(.headline)
                                Text(k.hint).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.padding(.horizontal,14).frame(minHeight:58).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier(k.id)
                }
            }.background(.white,in:RoundedRectangle(cornerRadius:20))
    }
}

struct DubuHome:View {
    @Environment(\.dismiss) private var dismiss
    @State private var selected:DubuTask?
    var standalone=false
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:20) {
                    Portrait(pet:.dog,width:128)
                    Text("두부 AI").font(.largeTitle.bold())
                    Text("내 아이폰에서 바로 처리해요").foregroundStyle(.secondary)
                    DubuCards(dubuTask:$selected)
                    if standalone {EnergyPanel().padding().accessibilityIdentifier("thermalPanel")}
                    Label("입력한 내용은 이 도구를 닫으면 사라져요",systemImage:"lock").font(.footnote).foregroundStyle(.secondary)
                }.padding(.horizontal,20).padding(.top,30)
            }.background(Color.paper)
            .toolbar {if !standalone {ToolbarItem(placement:.topBarLeading){Button("닫기"){dismiss()}}}}
        }.preferredColorScheme(.light).foregroundStyle(Color.ink).tint(.clay)
        .fullScreenCover(item:$selected){DubuDesk(kind:$0)}
    }
}

private actor DubuReader {
    static let shared=DubuReader()
    func image(_ data:Data)throws->String {
        try Task.checkCancellation()
        return try LocalReader.extract(data,type:.png)
    }
    func read(_ url:URL)throws->String {
        try Task.checkCancellation()

        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped {url.stopAccessingSecurityScopedResource()}}
        let type=try url.resourceValues(forKeys:[.contentTypeKey]).contentType ?? .data
        let text=try LocalReader.file(url,type:type)
        try SharedItem.validate(text)
        return text
    }
}
