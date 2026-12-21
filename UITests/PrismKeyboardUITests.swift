import XCTest
import UIKit

final class PrismKeyboardUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testKeyboardLaunchesAndTypes() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        let sharedStatus = app.staticTexts["Shared storage available"]
        let missingStatus = app.staticTexts["Shared storage unavailable"]
        for _ in 0..<5 {
            if sharedStatus.exists || missingStatus.exists { break }
            app.swipeUp()
        }
        if !sharedStatus.exists && !missingStatus.exists { print("SYNC STATUS TREE: \(app.debugDescription)") }
        XCTAssertTrue(sharedStatus.exists || missingStatus.exists, "Sync status label must be visible")
        let appHasSharedStorage = sharedStatus.exists
        print("APP SHARED STORAGE AVAILABLE: \(appHasSharedStorage)")
        app.tabBars.buttons["Themes"].tap()
        let purpleInApp = app.buttons["prism.app-theme.purple"]
        for _ in 0..<5 {
            if purpleInApp.exists && purpleInApp.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(purpleInApp.waitForExistence(timeout: 3)); purpleInApp.tap()
        XCTAssertEqual(purpleInApp.value as? String, "Selected")
        app.tabBars.buttons["Keyboard"].tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        settings.launch()
        try tapSettingsText(["General"], in: settings)
        try tapSettingsText(["Keyboard"], in: settings)
        try tapSettingsText(["Keyboards"], in: settings)
        if !settings.staticTexts["Prism"].exists {
            try tapSettingsText(["Add New Keyboard…", "Add New Keyboard...", "Add New Keyboard"], in: settings)
            try tapSettingsText(["Prism"], in: settings)
        }
        try tapSettingsText(["Prism"], in: settings)
        let fullAccess = settings.switches["Allow Full Access"].firstMatch
        XCTAssertTrue(fullAccess.waitForExistence(timeout: 5))
        if (fullAccess.value as? String) == "0" {
            fullAccess.tap()
            // Newer Settings versions can expose this confirmation outside alerts.
            let allow = settings.buttons["Allow"].firstMatch
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        let permissionEnabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: fullAccess)
        if XCTWaiter.wait(for: [permissionEnabled], timeout: 5) != .completed {
            print("FULL ACCESS SETTINGS TREE: \(settings.debugDescription)")
            XCTFail("Settings did not retain Allow Full Access"); return
        }
        app.terminate()
        app.launch()
        let field = app.descendants(matching: .any).matching(identifier: "prism.typing-test").firstMatch
        for _ in 0..<6 {
            if field.exists && field.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Typing field did not appear")
        field.tap()
        let firstKey = app.buttons["prism.key.h"]
        for _ in 0..<5 {
            if firstKey.exists { break }
            let next = app.buttons["Next keyboard"].firstMatch
            guard next.waitForExistence(timeout: 3) else {
                XCTFail("The keyboard switch key is unavailable"); return
            }
            next.tap()
            if firstKey.waitForExistence(timeout: 2) { break }
        }
        XCTAssertTrue(firstKey.waitForExistence(timeout: 5), "Prism did not stay visible after keyboard selection")
        app.buttons["prism.tool.Keyboard settings"].tap()
        let missingPermission = app.staticTexts["Enable Allow Full Access in iOS keyboard settings to save changes."]
        if missingPermission.exists {
            print("KEYBOARD FULL ACCESS TREE: \(app.debugDescription)")
            XCTFail("Keyboard still reports Full Access off after Settings enabled it"); return
        }
        app.buttons["prism.tool.Letters"].tap()
        for key in ["h", "e", "l", "l", "o"] {
            let button = app.buttons["prism.key." + key]
            XCTAssertTrue(button.waitForExistence(timeout: 3), "Keyboard disappeared before typing \(key)")
            button.tap()
        }
        XCTAssertTrue(app.buttons["prism.key.space"].exists, "Keyboard disappeared after typing")
        let value = field.value as? String ?? ""
        XCTAssertTrue(value.lowercased().contains("hello"), "Expected hello; received \(value)")
        // Exercise every letter and number close to a cell edge, where the old
        // visual gaps missed taps. No spaces means autocorrect cannot mask a wrong key.
        let edgeSequence = "qwertyuiopasdfghjklzxcvbnm1234567890"
        for character in edgeSequence {
            let button = app.buttons["prism.key." + String(character)]
            XCTAssertTrue(button.waitForExistence(timeout: 3))
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.55)).tap()
        }
        XCTAssertEqual((field.value as? String ?? "").lowercased(), "hello" + edgeSequence)
        XCTAssertFalse(app.buttons["prism.key.◎"].exists)
        app.buttons["prism.tool.GIFs and stickers"].tap()
        XCTAssertTrue(app.buttons["GIFs"].waitForExistence(timeout: 3))
        app.buttons["Stickers"].tap()
        XCTAssertTrue(app.staticTexts["Recent"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Trending"].exists)
        XCTAssertFalse(app.buttons["Favorites"].exists)
        app.buttons["GIFs"].tap()
        XCTAssertFalse(app.buttons["Mine"].exists)
        app.buttons["Search"].tap()
        for letter in "dog" { app.buttons["prism.key." + String(letter)].tap() }
        app.buttons["prism.key.search"].tap()
        XCTAssertTrue(app.staticTexts["Results"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Recent"].exists, "Recents must disappear during search")
        // iOS 26 may clear simctl's pre-launch clipboard during app installation.
        UIPasteboard.general.string = "Prism clipboard fixture"
        app.buttons["prism.tool.Saved clipboard"].tap()
        let paste = app.buttons["Paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 3), "System Paste control is missing")
        let pasteAvailable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: paste)
        let pasteReady = XCTWaiter.wait(for: [pasteAvailable], timeout: 5)
        if pasteReady != .completed { print("CLIPBOARD AVAILABILITY TREE: \(app.debugDescription)") }
        XCTAssertEqual(pasteReady, .completed, "The seeded text should be available to paste")
        paste.tap()
        let clip = app.buttons["Prism clipboard fixture"].firstMatch
        XCTAssertTrue(clip.waitForExistence(timeout: 5), "Pasted text was not saved")
        clip.tap()
        XCTAssertTrue((field.value as? String ?? "").hasSuffix("Prism clipboard fixture"))
        app.buttons["prism.tool.Letters"].tap()
        XCTAssertFalse(app.buttons["prism.tool.Voice typing options"].exists)
        XCTAssertFalse(app.buttons["prism.tool.Undo last autocorrection"].exists)
        app.buttons["prism.tool.Keyboard settings"].tap()
        XCTAssertFalse(app.buttons["prism.theme.purple"].exists, "Themes belong only in the app")
        XCTAssertFalse(app.buttons["Custom colors"].exists)
        XCTAssertFalse(app.buttons["prism.settings.copy-data"].exists)
        XCTAssertFalse(app.buttons["prism.settings.paste-setup"].exists)
        if !appHasSharedStorage {
            // A fake fixture key exercises local fallback without user credentials.
            UIPasteboard.general.string = "prism-fixture-api-key"
            let pasteKey = app.buttons["prism.settings.paste-key"]
            for _ in 0..<5 {
                if pasteKey.exists && pasteKey.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(pasteKey.waitForExistence(timeout: 3)); pasteKey.tap()
            XCTAssertTrue(app.staticTexts["GIPHY key saved"].waitForExistence(timeout: 3))
        }
        app.buttons["prism.tool.Letters"].tap()
        app.buttons["prism.key.space"].tap()
        for letter in "stds" { app.buttons["prism.key." + String(letter)].tap() }
        let abbreviation = app.buttons["prism.suggestion.1"]
        let spelling = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "STDs"), object: abbreviation)
        XCTAssertEqual(XCTWaiter.wait(for: [spelling], timeout: 5), .completed)
        abbreviation.tap()
        for letter in "from" { app.buttons["prism.key." + String(letter)].tap() }
        app.buttons["prism.suggestion.0"].tap()
        XCTAssertTrue((field.value as? String ?? "").hasSuffix("STDs from "), "Suggestion selection changed abbreviation or capitalization")
        app.buttons["prism.tool.Hide keyboard"].tap()
        app.tabBars.buttons["Saved"].tap()
        if appHasSharedStorage {
            app.buttons["prism.history.open"].tap()
            XCTAssertTrue(app.buttons["prism.history.clip.Prism clipboard fixture"].waitForExistence(timeout: 5), "Keyboard clip must appear in the host app automatically")
            print("AUTOMATIC KEYBOARD TO APP CLIP SYNC VERIFIED")
        }
        app.tabBars.buttons["Keyboard"].tap()
        field.tap()
        app.buttons["prism.tool.Saved clipboard"].tap()
        XCTAssertTrue(clip.waitForExistence(timeout: 3))
        clip.press(forDuration: 0.8)
        let deleteClip = app.buttons["Delete clip"].firstMatch
        XCTAssertTrue(deleteClip.waitForExistence(timeout: 3)); deleteClip.tap()
        let deleted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: clip)
        XCTAssertEqual(XCTWaiter.wait(for: [deleted], timeout: 3), .completed, "Long-press deletion failed")
        if appHasSharedStorage {
            app.buttons["prism.tool.Hide keyboard"].tap()
            app.tabBars.buttons["Saved"].tap()
            let removedFromApp = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["prism.history.clip.Prism clipboard fixture"])
            XCTAssertEqual(XCTWaiter.wait(for: [removedFromApp], timeout: 5), .completed, "Deletion must sync to the host app")
            print("AUTOMATIC CLIP DELETION SYNC VERIFIED")
            app.tabBars.buttons["Keyboard"].tap(); field.tap()
        }
        app.buttons["prism.tool.Letters"].tap()
        // Repeated taps in the containing app should present the selected
        // extension without restarting the app or touching a second field.
        for _ in 0..<3 {
            app.buttons["prism.tool.Hide keyboard"].tap()
            XCTAssertTrue(field.waitForExistence(timeout: 3))
            field.tap()
            XCTAssertTrue(firstKey.waitForExistence(timeout: 5), "First tap should reopen Prism")
        }
        app.buttons["prism.tool.Emoji"].tap()
        let grid = app.collectionViews["prism.emoji.grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        let smile = app.descendants(matching: .any).matching(identifier: "prism.emoji.item.😀").firstMatch
        XCTAssertTrue(smile.waitForExistence(timeout: 5)); smile.tap()
        XCTAssertTrue(grid.exists, "Picking an emoji should keep the picker open")
        app.buttons["prism.emoji.category.2"].tap()
        let wave = app.descendants(matching: .any).matching(identifier: "prism.emoji.item.👋").firstMatch
        XCTAssertTrue(wave.waitForExistence(timeout: 4))
        let waveFrame = wave.frame
        wave.press(forDuration: 0.8)
        let toned = app.buttons["prism.emoji.tone.👋🏽"]
        XCTAssertTrue(toned.waitForExistence(timeout: 3))
        XCTAssertEqual(wave.frame.midY, waveFrame.midY, accuracy: 2, "Opening skin tones must keep the grid still")
        XCTAssertLessThan(abs(toned.frame.midY - waveFrame.midY), 80)
        toned.tap()
        XCTAssertTrue((field.value as? String ?? "").hasSuffix("😀👋🏽"))
        app.buttons["prism.emoji.category.0"].tap()
        let recentTone = app.descendants(matching: .any).matching(identifier: "prism.emoji.recent.👋🏽").firstMatch
        XCTAssertTrue(recentTone.waitForExistence(timeout: 4))
        let recentFrame = recentTone.frame
        let recentSmile = app.descendants(matching: .any).matching(identifier: "prism.emoji.recent.😀").firstMatch
        let smileFrame = recentSmile.frame
        recentSmile.tap(); recentSmile.tap()
        XCTAssertEqual(recentSmile.frame.minX, smileFrame.minX, accuracy: 1)
        XCTAssertTrue((field.value as? String ?? "").hasSuffix("👋🏽😀😀"))
        app.buttons["prism.emoji.backspace"].tap()
        XCTAssertTrue((field.value as? String ?? "").hasSuffix("👋🏽😀"))
        XCTAssertTrue(grid.exists)
        grid.swipeLeft()
        XCTAssertTrue(grid.exists)
        XCTAssertTrue(!recentTone.exists || recentTone.frame.minX < recentFrame.minX - 5, "Grid should scroll horizontally")
        app.buttons["prism.emoji.category.9"].tap()
        XCTAssertTrue(app.buttons["prism.emoji.search"].exists)
        let emojiScreenshot = XCTAttachment(screenshot: app.screenshot()); emojiScreenshot.name = "Prism horizontal emoji browser"
        emojiScreenshot.lifetime = .keepAlways; add(emojiScreenshot)
        app.buttons["prism.tool.Letters"].tap()
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Prism typing and clipboard verified"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.buttons["prism.tool.Hide keyboard"].tap()
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["prism.key.h"])
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 3), .completed, "Hide arrow did not dismiss the keyboard")
    }

    func testAnimatedMediaPreviewAndReduceMotion() throws {
        let app = XCUIApplication()
        app.launchArguments = ["PRISM_ANIMATION_FIXTURE"]
        app.launch()
        let preview = app.images["prism.animated-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        func waitForDisplayedChanges(after count: Int) -> XCTWaiter.Result {
            let predicate = NSPredicate { _, _ in
                (Int(preview.value as? String ?? "") ?? -1) >= count + 3
            }
            let changes = XCTNSPredicateExpectation(predicate: predicate, object: nil)
            return XCTWaiter.wait(for: [changes], timeout: 8)
        }
        XCTAssertEqual(waitForDisplayedChanges(after: 0), .completed, "GIF preview must display several frame changes")
        app.buttons["Toggle Reduce Motion"].tap()
        let frozen = preview.value as? String ?? ""
        let pausedCount = try XCTUnwrap(Int(frozen))
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", frozen), object: preview)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 2), .timedOut, "Reduce Motion should pause animation")
        app.buttons["Toggle Reduce Motion"].tap()
        XCTAssertEqual(waitForDisplayedChanges(after: pausedCount), .completed, "Preview must resume when Reduce Motion is off")
        app.terminate()
    }

    func testAppClipboardHistoryDeletion() throws {
        let app = XCUIApplication(); app.launch()
        app.tabBars.buttons["Saved"].tap()
        app.buttons["prism.history.open"].tap()
        func add(_ text: String) {
            let draft = app.textFields["prism.history.draft"].firstMatch
            XCTAssertTrue(draft.waitForExistence(timeout: 3)); draft.tap(); draft.typeText(text)
            app.buttons["prism.history.save"].tap()
        }
        func row(_ text: String) -> XCUIElement { app.buttons["prism.history.clip." + text] }
        add("History fixture alpha"); add("History fixture beta"); add("History fixture gamma")
        row("History fixture alpha").press(forDuration: 0.8)
        app.buttons["Delete clip"].firstMatch.tap()
        XCTAssertFalse(row("History fixture alpha").exists)
        app.buttons["prism.history.select"].tap()
        row("History fixture beta").tap(); row("History fixture gamma").tap()
        XCTAssertEqual(row("History fixture beta").value as? String, "Selected")
        app.buttons["prism.history.delete-selected"].tap()
        app.buttons["Delete clips"].firstMatch.tap()
        XCTAssertFalse(row("History fixture beta").exists); XCTAssertFalse(row("History fixture gamma").exists)
        app.buttons["prism.history.select"].tap()
        add("History fixture delta"); add("History fixture epsilon")
        app.buttons["prism.history.delete-all"].tap()
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(row("History fixture delta").exists, "Cancelling Delete All must keep clips")
        app.buttons["prism.history.delete-all"].tap()
        app.buttons["Delete clips"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No saved clips yet"].waitForExistence(timeout: 3))
        app.terminate(); app.launch(); app.tabBars.buttons["Saved"].tap(); app.buttons["prism.history.open"].tap()
        XCTAssertTrue(app.staticTexts["No saved clips yet"].waitForExistence(timeout: 3), "Deletion must persist after relaunch")
    }

    private func tapSettingsText(_ options: [String], in settings: XCUIApplication) throws {
        for _ in 0..<7 {
            for name in options {
                let row = settings.cells.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
                let element = row.exists ? row : settings.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
                if element.waitForExistence(timeout: 1), element.isHittable {
                    element.tap()
                    print("Opened Settings row: \(name)")
                    return
                }
            }
            settings.swipeUp()
        }
        let attachment = XCTAttachment(screenshot: settings.screenshot())
        attachment.name = "Settings navigation"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("SETTINGS NAVIGATION FAILURE: \(settings.debugDescription)")
        XCTFail("Could not find Settings item: \(options.joined(separator: ", "))")
        throw NSError(domain: "PrismUITests", code: 1)
    }
}
