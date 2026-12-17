import Foundation

struct ToolProposal {
    let name:String
    let args:[String:String]
    init?(_ raw:String) {
        let head=raw.clean.groups(#"^<function=([a-z_]+)>"#)
        guard head.count==2,["calendar_create","calendar_modify","calendar_list","weather_get","naver_search","shortcut_create"].contains(head[1]),raw.clean.hasSuffix("</function>") else {return nil}
        name=head[1]
        var fields=[String:String]()
        guard let regex=try? NSRegularExpression(pattern:#"(?s)<parameter=([a-z_]+)>\s*(.*?)\s*</parameter>"#) else{return nil}
        for item in regex.matches(in:raw,range:NSRange(raw.startIndex...,in:raw)){
            guard let k=Range(item.range(at:1),in:raw),let v=Range(item.range(at:2),in:raw) else{return nil}
            let key=String(raw[k]),value=String(raw[v]).clean
            guard fields[key]==nil,value.count<=800,!value.has("<",">") else{return nil}
            fields[key]=value
        }
        if ["calendar_create","calendar_modify"].contains(name) && fields["requires_approval"]?.lowercased() != "true" {return nil}
        args=fields
    }
    func event(_ text:String)->EventPlan? {
        guard name=="calendar_create",let title=args["title"],!title.isEmpty,title.count<90,text.sub(" ","").contains(title.sub(" ","")),
              let day=args["date"],let hour=args["start_time"],let expected=EventPlan.day(text),
              text.has("시",":","정오","자정") else{return nil}
        let df=DateFormatter();df.locale=Locale(identifier:"en_US_POSIX");df.dateFormat="yyyy-MM-dd HH:mm"
        guard let d=df.date(from:day+" "+hour),df.string(from:d)==day+" "+hour,Calendar.current.isDate(d,inSameDayAs:expected) else{return nil}
        var plan=EventPlan(title:title,date:d)
        if let end=args["end_time"],let until=df.date(from:day+" "+end),until>d {
            plan.minutes=Int(until.timeIntervalSince(d)/60)
        }
        return plan
    }
    var routine:String? {
        guard name=="shortcut_create",let steps=args["steps"]?.data(using:.utf8),
              let rows=try? JSONSerialization.jsonObject(with:steps) as? [[String:Any]],(1...10).contains(rows.count) else{return nil}
        let labels=["get_weather":"날씨 가져오기","get_calendar":"일정 가져오기","open_naver_search":"네이버 검색","set_dnd":"집중 모드 설정","set_brightness":"밝기 조절","set_volume":"음량 조절","set_alarm":"알람 생성","timer":"타이머 시작","speak_text":"텍스트 말하기","show_notification":"알림 보기","open_app":"앱 열기","create_note":"메모 작성","ask_input":"입력 요청"]
        var result=[String]()
        for row in rows {
            guard let key=row["action"] as? String,let label=labels[key] else{return nil}
            let detail=["minutes","time","app","query","location","level","text","body"].compactMap{row[$0].map{String(describing:$0)}}.joined(separator:" ")
            result.append("\(result.count+1). \(label) "+String(detail.prefix(80)))
        }
        return "단축어 설계안 · "+(args["name"] ?? "나의 루틴")+"\n"+result.joined(separator:"\n")
    }
}
extension Brain {
    func propose(_ text:String,resources:URL?=Bundle.main.resourceURL,now:Date=Date()) throws ->ToolProposal? {
        let control=InferenceControl.shared
        try control.begin()
        let r=try read()
        let m=Self.foundation
        guard r.active["chat"] != nil,
              let a=r.active["tools"],let resources else{return nil}
        let model=try path(m,inference:true)
        let adapter=try path(a,inference:true)
        if bpe==nil {bpe=try KoreanBPE(resources.appendingPathComponent("vocab.bin"))}
        try control.check()
        guard let bpe,let ctx=ka_open(model.path) else {throw BenchError.invalidFile}
        defer{ka_close(ctx)}
        control.attach(ctx)
        guard ka_adapter(ctx,adapter.path)==0 else {throw UpdateError.corrupt}
        let t=try JSONDecoder().decode([[Int32]].self,from:Data(contentsOf:resources.appendingPathComponent("template.json")))
        let df=DateFormatter();df.locale=Locale(identifier:"ko_KR");df.dateFormat="yyyy-MM-dd(E)"
        let cal=Calendar.current
        let next=cal.date(byAdding:.day,value:1,to:now)!,later=cal.date(byAdding:.day,value:2,to:now)!
        let formatter=DateFormatter();formatter.locale=Locale(identifier:"en_US_POSIX");formatter.dateFormat="HH:mm"
        let stamp="\(df.string(from:now)) \(formatter.string(from:now)) [내일=\(df.string(from:next)) 모레=\(df.string(from:later))]"
        var ids=t[0]
        ids += try bpe.prompt(stamp).dropFirst(3).dropLast(9)
        ids += t[1]
        ids += try bpe.prompt(text).dropFirst(3).dropLast(9)
        ids += t[2]
        guard ids.count<=928 else{return nil}
        var result=[UInt8]()
        for step in 0..<min(210,1024-ids.count) {
            try control.check()
            let n=ka_next(ctx,ids,Int32(ids.count))
            try control.check(n)
            if n<0{throw BenchError.failed(n)}
            if step==0 && n != 128022{return nil}
            if n==128023 || n==128010 {return ToolProposal(String(decoding:result,as:UTF8.self))}
            if n<128000 {result+=bpe.decoded[Int(n)]}else if n != 128022{return nil}
            ids=[n]
        }
        return nil
    }
}
