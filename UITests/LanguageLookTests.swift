import XCTest

/// The main screens in French, Korean (#30), Dutch (#27) and Russian (#50), against a real server: a
/// picture of each to look at, and a check that nothing fell back to English.
final class LanguageLookTests: ServerTestCase {
    func testFrench() throws {
        try look(
            "fr", locale: "fr_FR", connect: "Connecter", use: "Utiliser ce serveur",
            compose: "Nouveau message",
            settings: "Paramètres", cancel: "Annuler", calendar: "Agenda")
    }

    func testKorean() throws {
        try look(
            "ko", locale: "ko_KR", connect: "연결", use: "이 서버 사용", compose: "새 메일", settings: "설정",
            cancel: "취소", calendar: "캘린더")
    }

    func testDutch() throws {
        try look(
            "nl", locale: "nl_NL", connect: "Verbinden", use: "Deze server gebruiken",
            compose: "Nieuw bericht", settings: "Instellingen", cancel: "Annuleren",
            calendar: "Agenda")
    }

    func testRussian() throws {
        try look(
            "ru", locale: "ru_RU", connect: "Подключиться", use: "Использовать этот сервер",
            compose: "Новое письмо", settings: "Настройки", cancel: "Отмена",
            calendar: "Календарь")
    }

    private func look(
        _ language: String, locale: String, connect: String, use: String, compose: String,
        settings: String,
        cancel: String, calendar: String
    ) throws {
        app.terminate()
        app.launchArguments = [
            "-plmail.resetForUITests", "YES", "-AppleLanguages", "(\(language))", "-AppleLocale",
            locale,
        ]
        app.launch()
        let api = try TestServer()
        let address = app.textFields.element(boundBy: 0)
        XCTAssertTrue(address.waitForExistence(timeout: timeout), "Onboarding never appeared.")
        attach("\(language)-onboarding")
        address.tap()
        address.typeText(api.server)
        let hidden = app.secureTextFields.element(boundBy: 0)
        let secret = hidden.exists ? hidden : app.textFields.element(boundBy: 1)
        secret.tap()
        secret.typeText(api.token)
        app.buttons[connect].firstMatch.tap()
        XCTAssertTrue(app.buttons[use].waitForExistence(timeout: timeout), "Not verified.")
        app.buttons[use].tap()

        let new = app.buttons[compose].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: timeout), "No compose button in \(language).")
        XCTAssertTrue(app.collectionViews.buttons.firstMatch.waitForExistence(timeout: timeout))
        attach("\(language)-list")

        new.tap()
        XCTAssertTrue(app.buttons[cancel].firstMatch.waitForExistence(timeout: timeout))
        attach("\(language)-compose")
        app.buttons[cancel].firstMatch.tap()

        app.collectionViews.buttons.element(boundBy: 0).tap()
        Thread.sleep(forTimeInterval: 4)
        attach("\(language)-reader")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        Thread.sleep(forTimeInterval: 2)
        attach("\(language)-sidebar")

        app.buttons[calendar].firstMatch.tap()
        Thread.sleep(forTimeInterval: 4)
        attach("\(language)-calendar")
    }
}
