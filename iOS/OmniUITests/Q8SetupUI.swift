import XCTest

#if targetEnvironment(simulator)
/// Open settings without downloading weights or changing existing data.
final class Q8SetupUI:XCTestCase {
    @MainActor func testSettingsEntry(){
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(ko)","-AppleLocale","ko_KR"]
        app.launch()
        let settings=app.buttons["설정"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout:20))
        XCTAssertTrue(settings.wait(for:\.isEnabled,toEqual:true,timeout:40))
        settings.tap()
        let manual=app.buttons["ZIP 또는 가중치 파일 열기"]
        XCTAssertTrue(manual.waitForExistence(timeout:10))
        let download=app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "8비트 모델")).firstMatch
        XCTAssertTrue(download.exists)
        XCTAssertTrue(app.buttons["모델 라이선스 및 사용 제한"].exists)
        app.buttons["완료"].firstMatch.tap()
        XCTAssertTrue(settings.waitForExistence(timeout:5))
    }
}
#endif
