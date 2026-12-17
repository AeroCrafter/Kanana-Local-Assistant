import Foundation
import EventKit
import EventKitUI
import SwiftUI
import AppIntents

enum Friend:Int,Codable,CaseIterable,Identifiable {
    case dog,seal,fox,rabbit,chick,cat
    var id:Int {rawValue}
    var name:String {["두부","모찌","단풍","보리","삐오","나비"][id]}
    var duty:String {["대화·기억","일정","검색","글쓰기","날씨","계산"][id]}
    var animal:String {["강아지","물범","여우","토끼","병아리","고양이"][id]}
    var tone:String {["다정하게","차분하고 꼼꼼하게","호기심 많고 명확하게","부드럽고 자연스럽게","밝고 짧게","간결하고 논리적으로"][id]}
}
struct EventPlan:Identifiable,Codable,Equatable {
    var id=UUID()
    var title:String
    var date:Date
    var minutes=60
    var location:String?
    var alertMinutes:Int?
    var detail:String {
        var detail=[String]()
        if let location {detail.append(location)}
        if let alertMinutes {detail.append("시작 "+String(alertMinutes)+"분 전 알림")}
        return detail.joined(separator:" · ")
    }
    static func day(_ text:String,now:Date=Date())->Date? {
        let cal=Calendar.current
        let start=cal.startOfDay(for:now)
        let m=text.groups(#"(?:(\d{4})년\s*)?(\d{1,2})월\s*(\d{1,2})일"#)
        if !m.isEmpty,let month=Int(m[2]),let day=Int(m[3]){
            var c=cal.dateComponents([.year],from:start)
            c.year=Int(m[1]) ?? c.year;c.month=month;c.day=day
            guard var d=cal.date(from:c),cal.component(.month,from:d)==month,cal.component(.day,from:d)==day else{return nil}
            if m[1].isEmpty && d<start {guard let next=cal.date(byAdding:.year,value:1,to:d),cal.component(.day,from:next)==day else{return nil};d=next}
            return d
        }
        let days=["일요일","월요일","화요일","수요일","목요일","금요일","토요일"]
        if let i=days.firstIndex(where:{text.contains($0)}) {
            let today=(cal.component(.weekday,from:start)+5)%7
            var delta=(i+6)%7-today
            if text.sub(" ","").contains("다음주") || delta<0 {delta+=7}
            return cal.date(byAdding:.day,value:delta,to:start)
        }
        let offset=text.contains("모레") ? 2 : text.contains("내일") ? 1 : text.contains("오늘") ? 0 : -1
        return offset<0 ? nil : cal.date(byAdding:.day,value:offset,to:start)
    }
    static func range(_ text:String,now:Date=Date())->DateInterval? {
        let cal=Calendar.current
        if let day=day(text,now:now),let end=cal.date(byAdding:.day,value:1,to:day){return DateInterval(start:day,end:end)}
        let q=text.sub(" ","")
        guard q.has("이번주","다음주","주말") else{return nil}
        let today=cal.startOfDay(for:now)
        let monday = -(cal.component(.weekday,from:today)+5)%7
        let start=monday+(q.has("다음주") ? 7:0)+(q.has("주말") ? 5:0)
        guard let begin=cal.date(byAdding:.day,value:start,to:today),let end=cal.date(byAdding:.day,value:q.has("주말") ? 2:7,to:begin) else{return nil}
        return DateInterval(start:q.has("남은") ? max(begin,today):begin,end:end)
    }
    static func excludesAlarm(_ t:String)->Bool {
        let short=t.sub(#"\s+"#)
        return !short.groups(#"(?:알림|알람)(?:은|는|을|를|도|만|이|이야)?(?:안(?!내)|없|빼|제외|취소|삭제|생략|끄|꺼|해제|말고|필요없|넣지|설정하지|추가하지|하지|주지|울리지|보내지|만들지|걸지|켜지)|알리(?:지는|지)마|알려(?:주지|주지는|주진)마"#).isEmpty
    }
    static func parse(_ t:String)->EventPlan? {
        let time=t.groups(#"(오전|오후|저녁|밤|아침)?\s*(\d{1,2})(?:시(?!간)(?:\s*(\d{1,2})분|\s*(반))?|:(\d{2}))"#)
        guard let d=day(t),!time.isEmpty,var h=Int(time[2]),h<24 else{return nil}
        let min=Int(time[3]) ?? Int(time[5]) ?? (time[4].isEmpty ? 0 : 30)
        if !time[1].isEmpty {
            guard (1...12).contains(h) else{return nil}
            h=h%12+(time[1].has("오후","저녁","밤") ? 12:0)
        } else if (1...12).contains(h) && time[5].isEmpty {return nil}
        guard min<60,let date=Calendar.current.date(bySettingHour:h,minute:min,second:0,of:d) else{return nil}
        var title=t.replacingOccurrences(of:time[0],with:" ").sub(#"(?:\d{4}년\s*)?\d{1,2}월\s*\d{1,2}일|(?:다음\s*주|이번\s*주)?\s*[월화수목금토일]요일|오늘|내일|모레"#)
        let duration=title.groups(#"(\d{1,3})(시간|분)\s*동안"#)
        let minutes=duration.isEmpty ? 60 : (Int(duration[1]) ?? 1)*(duration[2]=="분" ? 1:60)
        guard (1...1440).contains(minutes) else{return nil}
        title=title.sub(#"\d+(시간|분)\s*동안|(?:일정|캘린더|달력|스케줄)(?:에|으로|을)?|(?:등록|잡아|추가|저장|넣어|만들어|잡아줘|기록)(?:해)?\s*(?:줘|주세요|줄래)?[.!?]?"#).clean.sub(#"^에\s*|[을를]$"#).clean
        let alarm=t.groups(#"(?<!\d)(?:시작\s*)?(?:(\d{1,3}|한|두|세)\s*시간(?:\s*(?:(\d{1,2})\s*분|(반)))?|(\d{1,4})\s*분)\s*전(?:에)?\s*(?:미리\s*)?(?:알림|알려)(?:\s*(?:해\s*)?줘)?"#)
        let place=t.groups(#"(?:위치|장소)(?:는|은|를|을)?\s+([^.,!?]+?)(?:으로|로)\s*(?:적|해|설정|넣)"#)
        let declined=excludesAlarm(t)
        if let token=alarm.first,let range=title.range(of:token) {
            let before=String(title[..<range.lowerBound]).clean
            if declined && !before.isEmpty {title=before}
            else {title=title.replacingOccurrences(of:token,with:" ")}
        }
        title=title.sub(#"야 하는데.*"#).sub(#"(?:위치|장소)(?:는|은|를|을).*"#).sub(#"(?:잡아야|기입해|좀 해|해 줘|(?:미리\s*)?알림).*"#).sub(#"^[에 ]+|[ ,.?!]+$"#).clean
        var plan=EventPlan(title:title.isEmpty ? "새 일정":title,date:date,minutes:minutes)
        if !alarm.isEmpty && !declined {
            let hours=Int(alarm[1]) ?? ["한":1,"두":2,"세":3][alarm[1]] ?? 0
            let extra=Int(alarm[2]) ?? (alarm[3].isEmpty ? 0:30)
            if extra<60 {plan.alertMinutes=Int(alarm[4]) ?? (hours*60+extra)}
        }
        if !place.isEmpty {plan.location=place[1].clean}
        return plan
    }
}
struct Editor:UIViewControllerRepresentable {
    let store:EKEventStore,event:EKEvent,finish:(EKEventEditViewAction)->Void
    class Delegate:NSObject,EKEventEditViewDelegate {
        var finish:(EKEventEditViewAction)->Void
        init(_ action:@escaping(EKEventEditViewAction)->Void){finish=action}
        func eventEditViewController(_ controller:EKEventEditViewController,didCompleteWith action:EKEventEditViewAction){finish(action)}
    }
    func makeCoordinator()->Delegate {Delegate(finish)}
    func makeUIViewController(context:Context)->EKEventEditViewController {
        let ui=EKEventEditViewController()
        ui.eventStore=store;ui.event=event;ui.editViewDelegate=context.coordinator;return ui
    }
    func updateUIViewController(_ ui:EKEventEditViewController,context:Context){}
}
enum JobType:Equatable {
    case talk,draft,weather,calendar,create,search,math,memory,shortcut
    var helper:Friend {
        switch self {
        case .talk,.memory,.shortcut:return .dog
        case .draft:return .rabbit
        case .weather:return .chick
        case .create,.calendar:return .seal
        case .search:return .fox
        case .math:return .cat
        }
    }
    static func quickReply(_ text:String,pet:Friend,now:Date=Date())->String? {
        switch text.sub(#"[\s.!?~]+"#) {
        case "안녕","안녕하세요","안뇽":return "안녕하세요! "+pet.name+(pet == .fox ? "이에요.":"예요.")+" 무엇을 도와드릴까요?"
        case "고마워","고맙습니다","감사합니다","고마워요":return "도움이 돼서 기뻐요!"
        case "몇시야","지금몇시","지금몇시야","지금몇시예요":return "지금은 "+clock(now)+"예요."
        case "오늘며칠이야","오늘날짜","오늘무슨요일이야":return dayLabel(now)
        default:return nil
        }
    }
    // Omit the classifier only where its predictions cannot change the action.
    static func certainRoute(_ text:String)->[JobType] {
        let s=text.sub(#"\s+"#)
        if s.has("작성","써줘","고쳐","춥","덥","맑","추울","더울","비오"){return []}
        let result=route(text,Guess(base:0,special:0,confidence:0,score:0))
        if result == [.talk] {return []}
        if (result == [.weather] || result == [.math]) && s.has("내일","오늘","모레") {return []}
        return result
    }
    static func needsProposal(_ jobs:[JobType],_ text:String,requested:Bool)->Bool {
        guard jobs.count==1,let job=jobs.first else{return false}
        switch job {
        case .shortcut: return requested || text.count>12
        case .search: return requested || text.count>30
        case .weather: return requested
        case .create:
            guard let plan=EventPlan.parse(text) else{return false}
            if requested {return true}
            if text.has("장소","위치","에서") && plan.location==nil {return true}
            return text.count>22 && !text.has("동안","알림","알려") && plan.location==nil
        default:return false
        }
    }
    static func route(_ text:String,_ g:Guess)->[JobType] {
        let s=text.sub(#"\s+"#)
        if s.has("설명만","영어로번역","무슨뜻","이야기해줘"){return [.talk]}
        if s.has("기억해줘","기억해둬","기억목록","기억한","기억하고있","기억해?","내메모","메모해줘","기억보여"){return [.memory]}
        if s.has("단축어","아이폰자동화"){return [.shortcut]}
        if s.has("답장","문구","초안","문자써","메일써","다듬어") || (g.base==1 && g.confidence>0.77 && s.has("작성","써줘","고쳐")){return [.draft]}
        if s.has("네이버","검색해") {return [.search]}
        var jobs=[JobType]()
        if s.has("날씨","기온","비올","우산","강수","비가올","최고온도") || (g.special==5 && g.score>0.75 && s.has("춥","덥","맑","추울","더울","비오")) {jobs.append(.weather)}
        if s.has("일정","캘린더","약속","스케줄","달력","시간표") || (s.has("회의","모임","미팅","진료") && s.has("시",":","잡아","등록")) || (g.score>0.83 && (1...3).contains(g.special) && s.has("내일","오늘","모레")) {
            let modify=s.has("취소","변경","수정","삭제","미뤄","옮겨")
            let make=s.has("등록","추가","넣어","잡아","만들어","저장","기입","기록") || (s.has("시",":") && !s.has("보여","조회","있어","알려","확인") && !jobs.contains(.weather))
            jobs.append(make && !modify ? .create:.calendar)
        }
        if !jobs.isEmpty{return jobs}
        if calc(s) != nil || (g.base==2 && g.confidence>0.8 && s.contains(where:\.isNumber)) {return [.math]}
        return [.talk]
    }
    static func settlement(_ input:String)->String? {
        let fragment=input.sub(#"\s+"#)
        guard fragment.groups(#"[0-9](?:만|천|백|억|조)[0-9]"#).isEmpty,
              fragment.groups(#"[0-9](?:만)?원.*[0-9](?:만)?원"#).isEmpty,
              fragment.groups(#"[0-9]명.*[0-9]명"#).isEmpty,
              fragment.groups(#"[0-9][,.][,.]"#).isEmpty else{return nil}
        let matches=input.groups(#"(?<![0-9.,+\-])([0-9]{1,3}(?:,[0-9]{3}){1,3}|[0-9]{1,10})(?:\.([0-9]{1,4}))?\s*(만?)\s*원(?:을|씩)?\s*([0-9]{1,4})\s*명"#)
        guard matches.count==5,let amount=Int(matches[1].sub(",","")),amount<=9_999_999_999,
              let n=Int(matches[4]),n>0,(matches[2].isEmpty || matches[3]=="만") else{return nil}
        let part=matches[2]+String(repeating:"0",count:4-matches[2].count)
        let total=amount*(matches[3].isEmpty ? 1:10000)+(Int(part) ?? 0)
        guard total>0,total<=9_999_999_999 else{return nil}
        return "\(total)원 \(n)명이 나눠줘"
    }
    static func calc(_ input:String)->String? {
        if input.has("원") && input.has("명") && input.has(",",".") {
            guard let fixed=settlement(input) else{return nil}
            let whole=input.sub(#"\s+"#)
            if !whole.groups(#"^[0-9,\.]+만?원(?:을|씩)?[0-9]{1,4}명(?:이|으로|에게|한테)?(?:나눠줘|나누면|더치페이|분할|나눠|나누기|정산|씩)?[=?？]?$"#).isEmpty {
                return calc(fixed)
            }
            return nil
        }
        let s=input.sub(#"[\s,]"#).sub(#"(계산해줘|계산|얼마야|은얼마|알려줘|[=?？])"#)
        let parts=s.groups(#"^(-?\d{1,10}(?:\.\d{1,5})?)([+*/×÷\-]|더하기|빼기|곱하기|나누기)(-?\d{1,10}(?:\.\d{1,5})?)$"#)
        if !parts.isEmpty,let a=Double(parts[1]),let b=Double(parts[3]) {
            let value:Double
            switch parts[2] {
            case "+","더하기":value=a+b
            case "-","빼기":value=a-b
            case "×","*","곱하기":value=a*b
            default:if b==0{return "0으로 나눌 수 없어요."};value=a/b
            }
            return value.formatted(.number.precision(.fractionLength(0...6)))
        }
        let split=s.groups(#"^(\d{1,10})(만?)원(?:을|씩)?(\d{1,4})명(?:이|으로|에게|한테)?(?:나눠줘|나누면|더치페이|분할|나눠|나누기|정산|씩)?$"#)
        if !split.isEmpty,let a=Int(split[1]),let n=Int(split[3]),n>0{
            let total=a*(split[2]=="만" ? 10000:1)
            return "한 명당 \((total/n).formatted())원"+(total%n>0 ? " · 남는 금액 \(total%n)원":"")
        }
        let time=s.groups(#"^(\d{1,2}:\d\d)(?:에서|부터)?(\d{1,3})분(전|후|뒤)(?:는|에)?$"#)
        if !time.isEmpty {return LocalTools.call(["시각",time[1],(time[3]=="전" ? "-":"")+time[2]])}
        let korean=s.groups(#"^(\d{1,7})(만|천|백)?원(?:에서|중)(\d{1,7})(만|천|백)?원(?:빼줘|쓰면|빼면|쓰고남은돈)$"#)
        if !korean.isEmpty,let a=Int(korean[1]),let b=Int(korean[3]){
            let unit=["만":10000,"천":1000,"백":100]
            return (a*(unit[korean[2]] ?? 1)-b*(unit[korean[4]] ?? 1)).formatted()+"원"
        }
        let budget=s.groups(#"^(\d{1,9})원(?:에서|중)(\d{1,9})원(?:쓰면|쓰고|빼면|사용하면)(?:남는돈|잔액)?$"#)
        if !budget.isEmpty,let a=Int(budget[1]),let b=Int(budget[2]){return (a-b).formatted()+"원"}
        return nil
    }
    static func naver(_ s:String,original:String?=nil)->(String,URL)? {
        let source=original ?? s
        let newest=source.has("최신","최근","날짜순")
        let lowest=source.has("최저가","낮은 가격","저렴한 순","가격 낮은")
        var q=s.sub(#"^(네이버)(에서|로)?\s*"#).sub(#"^(뉴스|지도|쇼핑|블로그)(에서)?\s+"#).sub(#"\s*(검색|찾아)(해)?\s*(줘|주세요|줄래|부탁해|부탁해요)?[?.]?$"#).clean
        if source.contains("뉴스") && newest {
            q=q.sub(#"\s*(최신순|최신 소식|최근 소식|날짜순)(으로|로)?$"#).clean
        }
        if source.contains("쇼핑") && lowest {q=q.sub(#"\s*(최저가순|낮은 가격순|가격 낮은 순|저렴한 순)(으로|로)?$"#).clean}
        guard !q.isEmpty,q.count<=160 else{return nil}
        var url=URLComponents(string:"https://m.search.naver.com/search.naver")!
        var items=[URLQueryItem(name:"query",value:q)]
        if s.contains("지도"){
            var allowed=CharacterSet.urlPathAllowed;allowed.remove(charactersIn:"/?#%")
            guard let path=q.addingPercentEncoding(withAllowedCharacters:allowed),let link=URL(string:"https://map.naver.com/p/search/"+path) else{return nil}
            return (q,link)
        }
        if s.contains("쇼핑"){
            url=URLComponents(string:"https://search.shopping.naver.com/search/all")!
            if lowest {items.append(.init(name:"sort",value:"price_asc"))}
        }
        else if s.contains("뉴스") {
            items.append(.init(name:"where",value:"m_news"))
            if newest {items.append(.init(name:"sort",value:"1"))}
        }
        else if s.contains("블로그"){items.append(.init(name:"where",value:"m_blog"))}
        url.queryItems=items
        url.percentEncodedQuery=url.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        guard let link=url.url else{return nil}
        return (q,link)
    }
}
enum Weather {
    static let cities:[String:[Double]]={
        guard let file=Bundle.main.url(forResource:"cities",withExtension:"json"),let b=try? Data(contentsOf:file) else{return [:]}
        return (try? JSONDecoder().decode([String:[Double]].self,from:b)) ?? [:]
    }()
    struct Forecast:Decodable {
        struct Daily:Decodable {let time:[String],temperature_2m_max,temperature_2m_min,precipitation_probability_max:[Double]}
        let daily:Daily
    }
    static func inRange(_ target:Date,now:Date=Date())->Bool {
        var cal=Calendar(identifier:.gregorian);cal.timeZone=TimeZone(identifier:"Asia/Seoul")!
        let offset=cal.dateComponents([.day],from:cal.startOfDay(for:now),to:cal.startOfDay(for:target)).day ?? -1
        return (0...6).contains(offset)
    }
    static func get(_ input:String,targetDay:Date?=nil) async throws ->String {
        guard let city=cities.keys.sorted(by:{$0.count>$1.count}).first(where:{input.contains($0)}),let c=cities[city],c.count==2 else {return "어느 지역인가요? ‘내일 부산 날씨’처럼 지역도 적어 주세요."}
        var cal=Calendar(identifier:.gregorian);cal.timeZone=TimeZone(identifier:"Asia/Seoul")!
        if input.has("다음주","다음 주","모레 이후","글피","미세먼지") && EventPlan.day(input)==nil {return "조회할 날짜와 지역을 알려 주세요. 오늘부터 7일간의 기온과 강수 확률을 볼 수 있어요."}
        if let targetDay,!inRange(targetDay){throw PetProblem.invalid}
        let day=targetDay ?? EventPlan.day(input) ?? Date()
        let i=cal.dateComponents([.day],from:cal.startOfDay(for:Date()),to:cal.startOfDay(for:day)).day ?? 0
        guard (0...6).contains(i),!input.has("주말","이번 주","다음 주 전체") else{return "오늘부터 7일 안에서 하루를 골라 주세요."}
        let url=URL(string:"https://api.open-meteo.com/v1/forecast?latitude=\(c[0])&longitude=\(c[1])&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max&timezone=Asia%2FSeoul&forecast_days=7")!
        let session=URLSession(configuration:.ephemeral)
        defer {session.invalidateAndCancel()}
        let (stream,r)=try await session.bytes(for:URLRequest(url:url,timeoutInterval:12))
        var b=Data()
        for try await value in stream {
            guard b.count<65536 else{throw URLError(.dataLengthExceedsMaximum)}
            b.append(value)
        }
        guard (r as? HTTPURLResponse)?.statusCode==200,b.count<65536 else {throw URLError(.badServerResponse)}
        let d=try JSONDecoder().decode(Forecast.self,from:b).daily
        guard [d.time.count,d.temperature_2m_max.count,d.temperature_2m_min.count,d.precipitation_probability_max.count].allSatisfy({$0>i}) else {throw URLError(.cannotParseResponse)}
        return "\(city) · \(d.time[i])\n최저 \(d.temperature_2m_min[i])°  최고 \(d.temperature_2m_max[i])°\n최대 강수 확률 \(Int(d.precipitation_probability_max[i]))%  ·  Open-Meteo"
    }
}
struct AskPet:AppIntent {
    static var title:LocalizedStringResource="내 펫에게 물어보기"
    static var openAppWhenRun=true
    @Parameter(title:"요청") var question:String
    @MainActor func perform() async throws -> some IntentResult {
        PetInput.shared.pending=String(question.prefix(480))
        return .result()
    }
}
@MainActor final class PetInput:ObservableObject {
    static let shared=PetInput()
    @Published var pending=""
}
