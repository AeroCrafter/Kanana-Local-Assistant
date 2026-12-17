import SwiftUI
import MessageUI
import Translation
import EventKit

struct LifePanel:View {
    let request:LifeRequest
    @Environment(\.dismiss) var dismiss
    @State var profile=(try? LifeProfile.read()) ?? LifeProfile()
    @State var next:LifeRequest?
    var body:some View {
        NavigationStack{
            Group{
                switch request.tool {
                case .call,.mail,.sms:ContactDesk(request:request,profile:profile)
                case .translate:TranslationDesk(request:request,next:$next)
                case .review:ReviewDesk(request:request,profile:profile)
                case .travel:TripDesk(request:request,profile:profile,next:$next)
                case .shop:
                    if request.importedQuote != nil {ShopDesk(request:request,profile:profile)}
                    else {PriceBoard(request:request,profile:profile)}
                case .weather:ForecastDesk(request:request,profile:profile)
                case .search:SearchDesk(request:request)
                }
            }.scrollContentBackground(.hidden).background(Color.paper).scrollDismissesKeyboard(.interactively)
            .navigationTitle(request.tool.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("닫기"){dismiss()}}}
        }.sheet(item:$next){item in
            NavigationStack{ContactDesk(request:item,profile:profile).navigationTitle(item.tool.rawValue).navigationBarTitleDisplayMode(.inline).toolbar{Button("닫기"){next=nil}}}
        }.autocorrectionDisabled().tint(Color.clay).preferredColorScheme(.light)
    }
}
struct LifeLauncher:View {
    @ObservedObject var s:Session
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{Label("생활 비서",systemImage:"sparkles").font(.headline);Spacer();Label("기기에서 준비",systemImage:"lock").font(.caption).foregroundStyle(.secondary)}
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:7),count:3),spacing:7){
                ForEach(LifeTool.allCases){tool in
                    Button{
                        s.life=LifeRequest(tool)
                    }label:{
                        VStack(spacing:7){
                            if tool == .search {ServiceKind.naver.badge(24)}else{Image(systemName:tool.icon).font(.title3).foregroundStyle(Color.clay)}
                            Text(tool.rawValue).font(.footnote.weight(.medium)).foregroundStyle(Color.ink).multilineTextAlignment(.center)
                        }.frame(maxWidth:.infinity,minHeight:71).background(.white,in:RoundedRectangle(cornerRadius:15))
                    }.accessibilityIdentifier("life-\(tool.icon)")
                }
            }
        }.disabled(s.busy)
    }
}
struct OpenLifeMenu:View {
    @ObservedObject var s:Session
    var body:some View{
        Menu{
            ForEach(LifeTool.allCases){tool in
                Button(tool.rawValue,systemImage:tool.icon){s.life=LifeRequest(tool)}
            }
        }label:{Label("생활 비서",systemImage:"sparkles").font(.subheadline.bold()).padding(.horizontal,14).frame(minHeight:44).background(Color.oatmeal,in:Capsule())}
    }
}
struct ContactDesk:View {
    let request:LifeRequest
    let profile:LifeProfile
    @State var address=""
    @State var recipient=""
    @State var subject=""
    @State var prompt=""
    @State var notice=""
    @State var pick=false
    @State var compose=false
    @State var confirm=false
    @StateObject var writer=LocalWriter()
    @State var first=true
    @Environment(\.openURL) private var openURL
    var mail:Bool{request.tool == .mail}
    var phone:Bool{request.tool == .call}
    var dial:String {address.sub(#"[ \-()]"#)}
    var correct:Bool {
        if mail {return !address.clean.groups(#"^[^@\s,;<>]+@[^@\s,;<>]+\.[^@\s,;<>]+$"#).isEmpty}
        return !dial.groups(#"^\+?[0-9]{3,15}$"#).isEmpty
    }
    var body:some View {
        Form{
            if !request.text.isEmpty && request.seed.isEmpty {
                Section("내 요청"){Text(request.text).font(.subheadline).textSelection(.enabled)}
            }
            Section{
                Button("연락처에서 선택",systemImage:"person.crop.circle"){pick=true}
                if !recipient.isEmpty {Text(recipient).font(.headline)}
                TextField(mail ? "이메일 주소":"전화번호",text:Binding(get:{address},set:{address=$0;recipient=""}))
                    .keyboardType(mail ? .emailAddress:.phonePad).textInputAutocapitalization(.never)
            }header:{Text(phone ? "통화할 사람":"받는 사람")}footer:{Text("수신자는 직접 확인하세요. 고른 연락처는 저장하거나 AI에 보내지 않아요.")}
            if phone {
                Section{Button("전화 앱에서 확인",systemImage:"phone"){confirm=true}.disabled(!correct)}
            }else{
                Section("답장 도우미"){
                    TextField("받은 글 또는 답장할 요점",text:$prompt,axis:.vertical).lineLimit(2...6)
                    ScanButton(title:"받은 화면에서 글자 읽기"){prompt=$0}
                    Button("기기에서 초안 쓰기",systemImage:"sparkles"){
                        writer.write("아래 글에 답할 "+(mail ? "이메일":"문자")+" 본문만 "+profile.style+" 한국어로 짧게 작성해. 없는 사실을 지어내거나 실제로 전송했다고 쓰지 마.\n"+prompt)
                    }.disabled(prompt.clean.isEmpty || writer.busy)
                    WriterStatus(writer:writer)
                }
                Section{
                    if mail {TextField("제목",text:$subject)}
                    TextField("보낼 내용",text:$writer.text,axis:.vertical).lineLimit(4...12)
                    LocalCopy(text:writer.text)
                    Button(mail ? "Mail 작성창에서 확인":"메시지 작성창에서 확인",systemImage:"paperplane"){
                        if mail ? MFMailComposeViewController.canSendMail():MFMessageComposeViewController.canSendText(){compose=true}
                        else {notice=mail ? "Mail에 계정을 설정하거나 글을 복사해 다른 메일 앱에서 보내세요.":"이 기기에서 메시지를 보낼 수 없어요. 설정을 확인해 주세요."}
                    }.disabled(!correct || writer.text.clean.isEmpty || writer.busy || LifeRequest.guarded(writer.text+" "+subject))
                }header:{Text("최종 내용")}footer:{Text("작성창에서 수신자와 본문을 검토한 뒤 직접 보내세요.")}
            }
            if !notice.isEmpty{Section{Text(notice)}}
        }.onAppear{
            guard first else{return};first=false
            writer.text=request.seed
            if request.seed.isEmpty {prompt=request.text}
        }.onDisappear{writer.task?.cancel()}
        .sheet(isPresented:$pick){RecipientPicker(mail:mail){name,value in recipient=name;address=value;pick=false}}
        .sheet(isPresented:$compose){ContactSheet(mail:mail,address:mail ? address.clean:dial,subject:subject,bodyText:writer.text){v in compose=false;notice=v}.ignoresSafeArea()}
        .confirmationDialog("전화 연결 · \(recipient) \(address)",isPresented:$confirm,titleVisibility:.visible){
            Button("전화 걸기"){if correct,let u=URL(string:"tel:"+dial){openURL(u){ok in if !ok {notice="전화 앱을 열지 못했어요."}}}}
        }
    }
}
struct SendDraft:View {
    let text:String
    @Binding var next:LifeRequest?
    var body:some View {
        Button("문자로 전달 준비",systemImage:"message"){next=LifeRequest(.sms,": "+text)}
        Button("메일로 전달 준비",systemImage:"envelope"){next=LifeRequest(.mail,": "+text)}
    }
}
struct TranslationDesk:View {
    let request:LifeRequest
    @Binding var next:LifeRequest?
    @State var source=""
    @State var english=true
    @State var initialized=false
    @StateObject var writer=LocalWriter()
    var body:some View {
        Form{
            Section{
                Picker("방향",selection:$english){
                    Text("한국어 → 영어").tag(true);Text("영어 → 한국어").tag(false)
                }.pickerStyle(.segmented)
                TextField("번역할 문장을 넣어 주세요",text:$source,axis:.vertical).lineLimit(4...12)
                ScanButton(title:"사진에서 글자 읽기"){s in source=s;english = !s.groups("[가-힣]").isEmpty}
            }header:{Text("원문")}footer:{Text("고른 사진은 이 기기에서 읽고 저장하지 않아요. iCloud에만 있는 사진은 가져올 때 연결이 필요할 수 있어요.")}
            Section{
                if #available(iOS 18.0,*) {AppleTranslationPanel(source:source,english:english,writer:writer)}
                Button("카나나로 번역",systemImage:"pawprint"){
                    writer.write((english ? "Translate the following Korean into English. Output only the translation.":"다음 영어를 한국어로 번역해. 번역문만 출력해.")+"\n"+source)
                }.disabled(writer.busy || source.clean.isEmpty)
                WriterStatus(writer:writer)
            }footer:{Text("Apple 번역은 첫 사용 시 언어 파일을 요청할 수 있어요. 카나나는 설치된 모델을 사용해요.")}
            if !writer.text.isEmpty {
                Section("번역 결과"){
                    TextField("결과",text:$writer.text,axis:.vertical).lineLimit(3...14)
                    LocalCopy(text:writer.text)
                    SendDraft(text:writer.text,next:$next)
                }
            }
        }.onAppear{
            guard !initialized else{return}
            initialized=true;source=request.seed
            english=request.text.has("영어로","영문으로") || (source.isEmpty || !source.groups("[가-힣]").isEmpty) && !request.text.has("한국어로","한글로")
        }.onChange(of:english){_,_ in writer.task?.cancel();writer.text=""}
        .onChange(of:source){_,_ in writer.task?.cancel();writer.text=""}
        .onDisappear{writer.task?.cancel()}
    }
}
@available(iOS 18.0,*)
struct AppleTranslationPanel:View{
    let source:String,english:Bool
    @ObservedObject var writer:LocalWriter
    @State private var configuration:TranslationSession.Configuration?
    var body:some View{
        Button("Apple 번역 사용",systemImage:"character.bubble"){
            writer.problem="";writer.busy=true
            configuration = .init(source:Locale.Language(identifier:english ? "ko":"en"),target:Locale.Language(identifier:english ? "en":"ko"))
        }.disabled(source.clean.isEmpty || source.count>6000 || writer.busy || LifeRequest.guarded(source))
        .translationTask(configuration){session in
            let snapshot=source
            do{
                let result=try await session.translate(snapshot)
                if !Task.isCancelled {writer.text=result.targetText}
            }catch{if !Task.isCancelled{writer.problem="언어 파일을 확인하거나 카나나 번역을 이용해 주세요."}}
            writer.busy=false;configuration=nil
        }.onChange(of:source){_,_ in reset()}.onChange(of:english){_,_ in reset()}
    }
    func reset(){if configuration != nil{configuration=nil;writer.busy=false}}
}
struct ReviewDesk:View {
    let request:LifeRequest
    let profile:LifeProfile
    @State var naver=false
    @State var name=""
    @State var facts=""
    @State var ready=false
    @StateObject var writer=LocalWriter()
    var body:some View {
        Form{
            Section("내가 겪은 내용"){
                Picker("서비스",selection:$naver){Text("쿠팡").tag(false);Text("네이버 플레이스").tag(true)}.pickerStyle(.segmented)
                TextField(naver ? "방문한 장소":"구매한 제품",text:$name)
                TextField("직접 경험한 장점이나 아쉬운 점",text:$facts,axis:.vertical).lineLimit(4...8)
                Button("카나나로 다듬기",systemImage:"sparkles"){
                    writer.write("다음 실제 경험을 "+profile.style+" 한국어 리뷰로 2~3문장만 다듬어. 새로운 사실, 별점, 가격은 추가하지 마. 리뷰 본문만 써.\n대상 "+name+"\n경험 "+facts)
                }.disabled(name.clean.isEmpty || facts.clean.isEmpty || writer.busy)
                Button("내 문장 그대로 쓰기"){writer.text=facts}.disabled(facts.clean.isEmpty || writer.busy)
                WriterStatus(writer:writer)
            }
            Section{
                TextField("직접 확인하고 고칠 리뷰",text:$writer.text,axis:.vertical).lineLimit(4...12)
                LocalCopy(text:writer.text)
                ExternalLink(title:naver ? "네이버 MY플레이스 열기":"쿠팡 주문목록 열기",url:naver ? WebAction.place.url:WebAction.orders.url)
            }header:{Text("리뷰 초안")}footer:{Text("사실이 맞는지 확인하고 복사하세요. 해당 서비스에서 구매·방문을 확인한 뒤 직접 붙여 넣고 게시하세요.")}
        }.onAppear{if !ready{ready=true;naver=request.text.contains("네이버");facts=request.seed}}
        .onDisappear{writer.task?.cancel()}
    }
}
struct SearchDesk:View{
    let request:LifeRequest
    @State private var initialized=false
    @State var query=""
    var body:some View{
        Form{
            Section{
                SearchEntry("검색어",text:$query,id:"lifeSearch")
                ExternalLink(title:"네이버에서 검색",url:WebAction.search(query).url)
                ExternalLink(title:"네이버 쇼핑 가격비교 열기",url:WebAction.prices(query).url)
            }footer:{Text("버튼을 누르면 입력한 검색어만 해당 사이트로 보내요. 연락처와 비밀번호 등은 검색하지 마세요.")}
        }.onAppear{if !initialized{initialized=true;query=request.text}}
    }
}
struct ForecastDesk:View {
    let request:LifeRequest
    let profile:LifeProfile
    @State var city=""
    @State var day=0
    @State var output=""
    @State var busy=false
    var body:some View{
        Form{
            Section{
                Picker("지역",selection:$city){
                    Text("선택").tag("")
                    ForEach(Weather.cities.keys.sorted(),id:\.self){Text($0).tag($0)}
                }
                Picker("날짜",selection:$day){ForEach(0..<7,id:\.self){i in Text(i==0 ? "오늘":(i==1 ? "내일":"\(i)일 후")).tag(i)}}
            }header:{Text("날씨")}footer:{Text("조회를 누르면 \(city.isEmpty ? "선택 지역":city)의 대표 좌표만 Open-Meteo로 보냅니다. 현재 위치와 대화 내용은 보내지 않습니다.")}
            Section{
                Button("예보 조회",systemImage:"cloud.sun"){Task{
                    busy=true;defer{busy=false}
                    guard let d=Calendar.current.date(byAdding:.day,value:day,to:Date()) else{return}
                    let f=DateFormatter();f.locale=Locale(identifier:"ko_KR");f.dateFormat="yyyy년 M월 d일"
                    do{output=try await Weather.get(city+" "+f.string(from:d))}
                    catch{output="현재 예보를 받지 못했어요. 인터넷 연결을 확인해 주세요."}
                }}.disabled(city.isEmpty || busy)
                if busy{ProgressView()}
                if !output.isEmpty {Text(output).textSelection(.enabled)}
            }
        }.disabled(busy).onChange(of:city){_,_ in output=""}.onChange(of:day){_,_ in output=""}
        .onAppear{
            city=Weather.cities.keys.sorted(by:{$0.count>$1.count}).first(where:{request.text.contains($0)}) ?? (request.text.isEmpty || request.text.sub(#"오늘|내일|모레|날씨|알려줘|어때|\s|[?]"#).isEmpty ? profile.home:"")
            if let d=EventPlan.day(request.text){
                let interval=Calendar.current.dateComponents([.day],from:Calendar.current.startOfDay(for:Date()),to:d).day ?? 0
                if (0...6).contains(interval){day=interval}else{output="7일 안에서 조회할 날을 다시 선택하세요.";city=""}
            }
        }
    }
}
