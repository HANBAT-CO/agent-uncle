import XCTest

// Run against the offline picker host on a fresh simulator containing two synthetic photos.
final class OrderPickerUITests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "com.hanbatco.agentUncle")

    func element(_ fragment: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
    }

    func tap(_ fragment: String) {
        let button = element(fragment)
        XCTAssertTrue(button.waitForExistence(timeout: 10), fragment)
        button.tap()
    }

    func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testAccountPages() throws {
        continueAfterFailure = false
        app.launch()
        tap("취소")
        tap("AI 주문서 요약")
        tap("내 설정")
        XCTAssertTrue(element("서비스 이용약관").waitForExistence(timeout: 5))
        XCTAssertTrue(element("개인정보처리방침").exists)
        XCTAssertFalse(element("결제 관리").exists)
        capture("06-Settings")
        tap("계정 및 프로필")
        XCTAssertTrue(element("fixture@example.invalid").waitForExistence(timeout: 5))
        capture("07-Profile")
    }

    func testGalleryAndFiles() throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        tap("캡처본이나 엑셀 파일 첨부")
        XCTAssertTrue(element("엑셀 파일").exists)
        capture("01-Attachment-source")
        tap("사진 보관함")
        let nav = app.navigationBars["Photos"]
        XCTAssertTrue(nav.waitForExistence(timeout: 10))
        XCTAssertTrue(nav.staticTexts["Select up to 20 photos."].exists)
        let images = app.images.matching(identifier: "PXGGridLayout-Info")
        XCTAssertTrue(images.element(boundBy: 1).waitForExistence(timeout: 10))
        for index in 0..<2 {
            let frame = images.element(boundBy: index).frame
            app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
                .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        }
        capture("02-Ordered-multiple-photos")
        nav.buttons["Done"].tap()
        XCTAssertTrue(element("파일 더 추가하기").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(element(".jpg").exists, app.debugDescription)
        XCTAssertTrue(element(".png").exists, app.debugDescription)
        capture("03-Converted-HEIC-and-PNG")
        tap("파일 더 추가하기")
        tap("사진 보관함")
        XCTAssertTrue(nav.staticTexts["Select up to 18 photos."].waitForExistence(timeout: 10))
        nav.buttons["Cancel"].tap()
        XCTAssertTrue(element(".jpg").exists)
        tap("파일 더 추가하기")
        tap("엑셀 파일")
        let browse = app.buttons.matching(NSPredicate(format: "label == %@", "Browse")).firstMatch
        let location = element("On My iPhone")
        XCTAssertTrue(browse.waitForExistence(timeout: 5) || location.exists || app.navigationBars["Recents"].exists, app.debugDescription)
        capture("04-Excel-in-Files")
        let workbook = element("picker-workbook")
        if !workbook.exists {
            if browse.exists && !browse.isSelected { browse.tap() }
            if !workbook.exists && location.waitForExistence(timeout: 3) { location.tap() }
        }
        XCTAssertTrue(workbook.waitForExistence(timeout: 5), app.debugDescription)
        workbook.tap()
        if app.buttons["Open"].waitForExistence(timeout: 2) && app.buttons["Open"].isEnabled { app.buttons["Open"].tap() }
        XCTAssertTrue(element(".xlsx").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["추가 완료"].isEnabled)
        capture("05-Mixed-attachments")
    }
}
