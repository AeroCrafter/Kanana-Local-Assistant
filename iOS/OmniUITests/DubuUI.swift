import XCTest

final class DubuUI:XCTestCase {
    @MainActor func testThree() throws {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments += ["--dubu-tools","-AppleLanguages","(ko)","-AppleLocale","ko_KR"]
        app.launch()
        func tap(_ id:String){
            let b=app.buttons[id].firstMatch
            XCTAssertTrue(b.waitForExistence(timeout:15),id)
            XCTAssertTrue(b.isHittable,id);b.tap()
        }
        func shot(_ name:String){
            let image=XCTAttachment(screenshot:app.screenshot())
            image.name=name;image.lifetime = .keepAlways;add(image)
        }
        XCTAssertTrue(app.buttons["dubu.basket"].waitForExistence(timeout:10))
        if app.staticTexts["energyStatus"].exists {print("DUBU",app.staticTexts["energyStatus"].label)}
        shot("welcome")
        for (tag,icon) in [("reply","bubble.left.and.text.bubble.right"),("notice","doc.text.viewfinder"),("price","basket")] {
            tap("dubu."+icon)
            tap("execute")
            XCTAssertTrue(app.staticTexts["problem"].waitForExistence(timeout:5))
            tap("sample")
            XCTAssertTrue(app.buttons["sample"].wait(for:\.isEnabled,toEqual:true,timeout:20))
            Thread.sleep(forTimeInterval:0.4)
            shot(tag+"Input")
            tap("execute")
            if tag=="reply",app.buttons["execute"].label=="중지" {shot("generating")}
            let result=app.staticTexts["result"]
            let ready=XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in result.exists || app.staticTexts["problem"].exists }, object:nil)
            _=XCTWaiter.wait(for:[ready],timeout:170)
            if !result.exists {shot(tag+"Error");XCTFail("missing "+tag);return}
            Thread.sleep(forTimeInterval:0.6)
            shot(tag+"Output")
            let text=result.label
            if tag=="notice"{for value in ["서울숲","4월 18일","도시락"]{XCTAssertTrue(text.contains(value))}}
            if tag=="price"{for value in ["B가 한 개당 50원","750원","700원"]{XCTAssertTrue(text.contains(value))}}
            if tag=="reply"{
                let evidence=app.staticTexts["modelEvidence"]
                XCTAssertTrue(evidence.exists)
                XCTAssertTrue(evidence.label.contains("직접 생성"))
                XCTAssertTrue(evidence.label.range(of:#"[1-9][0-9]*토큰"#,options:.regularExpression) != nil)
                XCTAssertFalse(app.staticTexts["간편 교정 · 열 보호 중"].exists)
                XCTAssertTrue(text.contains("10분") && text.contains("회의") && (text.contains("늦") || text.contains("지각") || text.contains("지연")) && !text.contains("같아.") && !text.contains("미안해.") && !text.contains("일찍") && (text.contains("니다") || text.contains("요")))}
            tap("비우기")
            XCTAssertFalse(result.exists)
            tap("closeTool")
        }
    }

    @MainActor func testCancelAndRetry() {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--dubu-tools","-AppleLanguages","(ko)","-AppleLocale","ko_KR"]
        app.launch()
        let reply=app.buttons["dubu.bubble.left.and.text.bubble.right"]
        XCTAssertTrue(reply.waitForExistence(timeout:10))
        reply.tap()
        let sample=app.buttons["sample"],go=app.buttons["execute"]
        XCTAssertTrue(sample.waitForExistence(timeout:5))
        sample.tap()
        go.tap()
        let writing=app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@", "첫 토큰 생성")).firstMatch
        XCTAssertTrue(writing.waitForExistence(timeout:90))
        XCTAssertEqual(go.label,"중지")
        go.tap()
        XCTAssertTrue(sample.wait(for:\.isEnabled,toEqual:true,timeout:20))
        XCTAssertFalse(app.staticTexts["result"].exists)
        XCTAssertFalse(app.staticTexts["modelEvidence"].exists)
        go.tap()
        XCTAssertTrue(app.staticTexts["result"].waitForExistence(timeout:150))
        XCTAssertTrue(app.staticTexts["modelEvidence"].exists)
    }
}
