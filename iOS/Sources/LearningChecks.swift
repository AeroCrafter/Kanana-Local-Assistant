import Foundation

extension Session {
    // Production execution and storage paths, isolated from the owner's routines.
    // The only real lookups in this test are time and battery.
    func checkLearning(_ key:String,restore:String?)async throws->[String:String]{
        let fixture=restore ?? key
        guard qaID==key,fixture.count==12,fixture.allSatisfy(\.isHexDigit) else{throw PetProblem.invalid}
        let dir=LocalHost.support.appendingPathComponent("LearningQA").appendingPathComponent(fixture,isDirectory:true)
        let habits=HabitController(root:dir,defaults:nil)
        let pocket=PocketAssistant(root:dir,learning:habits)
        let disk=HabitDisk(url:dir.appendingPathComponent("PetLocal/learned-routines.json"))
        var r=[String:String]()
        habits.refresh()
        if restore != nil {
            let saved=try disk.read()
            r["valid"]=String(saved.valid)
            r["afterRestart"]=String(saved.resolve("평소대로",at:Date())?.steps==[.date])
            let chosen=habits.resolved("아침 브리핑")?.steps
            r["correctedStillBound"]=String(chosen==[.date])
            let read=try await pocket.readOnly("아침 브리핑")
            r["replayed"]=String(!read.isEmpty)
            try habits.reset()
            let empty=try disk.read()
            r["reset"]=String(empty==RoutineLearning())
            try FileManager.default.removeItem(at:dir)
            return r
        }
        guard !FileManager.default.fileExists(atPath:dir.path) else{throw PetProblem.invalid}
        r["before"]=String(habits.resolved("평소대로") != nil)
        for i in 1...3 {
            let output=try await pocket.readOnly("현재 시간 알려줘")
            guard !output.isEmpty,let item=habits.memory.items.first else{throw PetProblem.invalid}
            r["count\(i)"]=String(habits.memory.successes(item,now:Date()).count)
            r["state\(i)"]=item.status(Date())
        }
        let reloaded=try disk.read()
        r["promoted"]=String(reloaded.valid && reloaded.items.first?.established==true && reloaded.resolve("평소대로",at:Date())?.steps==[.date])
        r["after"]=String(!(try await pocket.readOnly("평소대로")).isEmpty)
        guard let first=habits.memory.items.first else{throw PetProblem.invalid}
        try habits.markWrong(first.id)
        r["afterDislike"]=String(habits.resolved("평소대로")==nil)
        try habits.teach(.morning,steps:[.date],saved:pocket.book,replacing:first.id)
        r["correction"]=String(!(try await pocket.readOnly("아침 브리핑")).isEmpty)
        let count=habits.memory.items.count
        do{_=try await pocket.readOnly("25분 타이머 시작해줘");r["effectRejected"]="false"}
        catch{r["effectRejected"]=String(habits.memory.items.count==count)}
        do{_=try await pocket.readOnly("배터리 확인하지 마");r["negative"]="false"}
        catch{r["negative"]="true"}
        let failure=PetRoutine(name:"테스트 실패",steps:[.calendar(1)])
        do{_=try await habits.assess(failure,expect:nil){throw PetProblem.calendar}}
        catch PetProblem.calendar{}
        r["failedExcluded"]=String(habits.memory.exact(failure.steps,at:Date())?.failure == .calendar && habits.memory.ranked(at:Date()).allSatisfy{$0.steps != failure.steps})
        let prior=habits.memory
        habits.setEnabled(false)
        _=try await pocket.readOnly("현재 시간 알려줘")
        r["paused"]=String(habits.memory==prior && habits.resolved("아침 브리핑")==nil)
        do{_=try await pocket.readOnly("아침 브리핑 확인");r["offBlocked"]="false"}
        catch PetProblem.interrupted {r["offBlocked"]="true"}
        habits.setEnabled(true)
        var timeline=RoutineLearning()
        let now=Date(),trial=try timeline.record([.battery],at:now)
        timeline.clean(now.addingTimeInterval(10800))
        r["expiryAt3h"]=String(timeline.lookup(trial.id,at:now.addingTimeInterval(10800))==nil && timeline.items.isEmpty)
        // Inject only test data, never request access to the calendar or timer.
        return r
    }
}
