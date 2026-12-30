// SPDX-License-Identifier: GPL-3.0-only
// Real system Files taps against the production editor hosted in a simulator.
// Readiness and operation feedback use synthetic in-memory artwork. The
// refresh callback is a spy; this target never refreshes a real SpringBoard,
// exercises Facet startup or accesses a device cache.
import XCTest

final class KeypadImportUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        if let run = testRun, run.failureCount > 0 {
            capture("Failure")
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "Accessibility tree at failure"
            tree.lifetime = .keepAlways
            add(tree)
        }
        app.terminate()
    }

    private var importButton: XCUIElement { app.buttons["keypad-import-button"] }
    private var count: XCUIElement { app.descendants(matching: .any)["keypad-preview-count"] }
    private var title: XCUIElement { app.descendants(matching: .any)["keypad-theme-title"] }
    private var success: XCUIElement { app.descendants(matching: .any)["keypad-import-success"] }
    private var checkResult: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "keypad-check-result").firstMatch
    }
    private var checkError: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "keypad-check-error").firstMatch
    }
    private var retryButton: XCUIElement { app.buttons["keypad-check-retry"] }
    private var navigationBar: XCUIElement { app.navigationBars["Passcode Theme"] }
    private var form: XCUIElement { app.collectionViews.firstMatch }
    private var applyButton: XCUIElement { navigationBar.buttons["keypad-apply-button"] }
    private var restoreButton: XCUIElement { form.buttons["keypad-restore-button"] }
    private var operationAlert: XCUIElement { app.alerts.firstMatch }
    private var fixtureStatus: XCUIElement { app.staticTexts["keypad-ui-harness"] }
    private var failure: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "keypad-import-error").firstMatch
    }
    private var pickerCancel: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ==[cd] %@ OR label ==[cd] %@", "Cancel", "Hủy")).firstMatch
    }

    private func launch(language: String, style: String, failFirstCheck: Bool = false,
                        allowMemoryWrites: Bool = false) {
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "vi" ? "vi_VN" : "en_US"]
        app.launchEnvironment["KEYPAD_UI_STYLE"] = style
        app.launchEnvironment["KEYPAD_UI_INSPECTION"] = failFirstCheck ? "fail-once" : "ready"
        app.launchEnvironment["KEYPAD_UI_MEMORY_WRITES"] = allowMemoryWrites ? "1" : "0"
        app.launch()
        XCTAssertTrue(importButton.waitForExistence(timeout: 15), "The production import control is missing")
        XCTAssertTrue(app.staticTexts["keypad-ui-harness"].exists)
        XCTAssertTrue(navigationBar.exists, "The feature title must remain English")
        XCTAssertTrue(importButton.label.contains("Import"),
                      "Passcode Theme must remain English under the requested launch language: " + importButton.label)
        XCTAssertFalse(app.buttons["Wallpaper"].exists, "The removed Wallpaper option is still exposed")
        XCTAssertFalse(app.buttons["Hình nền"].exists, "The removed Wallpaper option is still exposed")
        XCTAssertFalse(app.buttons["keypad-check-button"].exists, "System inspection must start without a Check button")
        if failFirstCheck {
            XCTAssertTrue(checkError.waitForExistence(timeout: 15), "Automatic inspection did not show its failure inline")
            XCTAssertFalse(checkResult.exists, "Failed inspection incorrectly reported ready")
        } else {
            XCTAssertTrue(checkResult.waitForExistence(timeout: 15), "System inspection did not run automatically on opening")
            XCTAssertFalse(retryButton.exists, "Retry should only appear after a failed inspection")
        }
        verifyToolbarApply(enabled: false)
    }

    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private func verifyToolbarApply(enabled: Bool) {
        XCTAssertTrue(applyButton.waitForExistence(timeout: 5), "Apply must be inside the navigation bar")
        XCTAssertEqual(app.buttons.matching(identifier: "keypad-apply-button").count, 1,
                       "Only one Apply control should be exposed")
        XCTAssertEqual(applyButton.label, "Apply")
        XCTAssertEqual(applyButton.isEnabled, enabled, "Apply readiness does not match the import and automatic inspection state")
        let bar = navigationBar.frame
        let button = applyButton.frame
        XCTAssertGreaterThan(button.width, 0)
        XCTAssertGreaterThan(button.midX, bar.midX, "Apply must be at the right side of the navigation bar")
        XCTAssertGreaterThanOrEqual(button.minY, bar.minY - 2, "Apply is outside the top toolbar")
        XCTAssertLessThanOrEqual(button.maxY, bar.maxY + 2, "Apply is outside the top toolbar")
        XCTAssertFalse(form.buttons["keypad-apply-button"].exists, "Apply must not remain in a Form row")
    }

    private func wait(_ message: String, timeout: TimeInterval = 15, _ condition: @escaping () -> Bool) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed, message)
    }

    private func scrollTo(_ element: XCUIElement) {
        for _ in 0..<7 {
            if element.exists && element.isHittable && element.frame.maxY < app.frame.maxY - 50 { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.exists && element.isHittable, "An editor control could not be reached")
    }

    private func scrollToImport() {
        for _ in 0..<7 {
            if importButton.exists && importButton.isHittable { return }
            app.swipeDown()
        }
        XCTAssertTrue(importButton.isHittable, "Import was not reachable after returning from Files")
    }

    private func openPicker() {
        scrollToImport()
        XCTAssertTrue(importButton.isEnabled)
        importButton.tap()
        // On a loaded simulator, the remote Files sheet can appear before its
        // controls enter the accessibility tree. Wait for readiness without
        // replacing the real picker or skipping cancellation/selection checks.
        XCTAssertTrue(pickerCancel.waitForExistence(timeout: 30), "Apple's document picker did not finish loading its controls")
        wait("The Files cancel control did not become interactive", timeout: 10) {
            self.pickerCancel.isHittable
        }
    }

    private func location(_ labels: [String]) -> XCUIElement {
        let predicates = labels.map { NSPredicate(format: "label BEGINSWITH[cd] %@", $0) }
        return app.descendants(matching: .any).matching(NSCompoundPredicate(orPredicateWithSubpredicates: predicates)).firstMatch
    }

    private func selectFile(_ filename: String, screenshot: String? = nil) {
        openPicker()
        let basename = (filename as NSString).deletingPathExtension
        // Only system Files cells qualify; editor labels cannot satisfy this.
        let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH[c] %@", basename)).firstMatch
        for _ in 0..<4 {
            if file.waitForExistence(timeout: 2) && file.isHittable { break }
            let folder = app.cells.matching(NSPredicate(
                format: "label BEGINSWITH[cd] %@", "Facet UI Harness")).firstMatch
            if folder.exists && folder.isHittable { folder.tap(); continue }
            let local = app.cells.matching(NSCompoundPredicate(orPredicateWithSubpredicates: [
                NSPredicate(format: "label BEGINSWITH[cd] %@", "On My iPhone"),
                NSPredicate(format: "label BEGINSWITH[cd] %@", "Trên iPhone của tôi"),
                NSPredicate(format: "label BEGINSWITH[cd] %@", "Trên iPhone")
            ])).firstMatch
            if local.exists && local.isHittable { local.tap(); continue }
            let browse = app.buttons.matching(NSPredicate(format: "label ==[cd] %@ OR label ==[cd] %@", "Browse", "Duyệt")).firstMatch
            if browse.exists && browse.isHittable { browse.tap() }
        }
        if !file.exists, let search = app.searchFields.firstMatch as XCUIElement?, search.exists {
            // iOS 27's icon-mode Files browser sometimes leaves the app folder
            // selected without exposing its children to XCTest. Search the real
            // picker rather than replacing it with an in-memory file dialog.
            search.tap()
            search.typeText(basename)
        }
        XCTAssertTrue(file.waitForExistence(timeout: 10), "Synthetic archive is missing from the system Files picker: " + filename)
        XCTAssertTrue(file.isEnabled, "The .passthm/ZIP item is disabled in Files")
        XCTAssertTrue(file.isHittable)
        if let screenshot { capture(screenshot) }
        file.tap()
        let open = app.buttons.matching(NSPredicate(format: "label ==[cd] %@ OR label ==[cd] %@", "Open", "Mở")).firstMatch
        if open.waitForExistence(timeout: 1) && open.isHittable { open.tap() }
        wait("Files did not dismiss after selecting a document") {
            !self.pickerCancel.exists || !self.pickerCancel.isHittable
        }
    }

    private func verifyImport(_ filename: String, screenshot: String) {
        XCTAssertTrue(success.waitForExistence(timeout: 15), "Selecting the document did not publish an editor result")
        XCTAssertTrue(success.label.contains(filename), success.label)
        XCTAssertTrue(success.label.hasPrefix("Imported"), "Import feedback must remain English: " + success.label)
        wait("The editor remained blocked after import") { self.importButton.isEnabled }
        capture(screenshot + "-import")
        scrollTo(count)
        wait("The imported 0–9 images did not reach the editor") { self.count.value as? String == "10" }
        let imageIdentifiers = (0...9).map { "keypad-image-\($0)" }
        let thumbnails = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier IN %@", imageIdentifiers))
        wait("The imported key thumbnails did not appear") {
            // Resolve the complete grid with one accessibility query. Ten
            // sequential snapshots can exhaust the wait on a loaded simulator
            // even while all ten thumbnails are already visible.
            thumbnails.count == imageIdentifiers.count
        }
        XCTAssertTrue(title.label.contains((filename as NSString).deletingPathExtension), title.label)
        XCTAssertTrue(app.buttons["keypad-remove-button"].exists)
        wait("Importing a complete theme did not enable Apply after automatic inspection") {
            self.applyButton.exists && self.applyButton.isEnabled
        }
        verifyToolbarApply(enabled: true)
        capture(screenshot + "-preview")
    }

    private func verifyEnabledApplyPreview(_ screenshot: String) {
        // Automatic inspection uses the production store's IO seam with a
        // read-only memory fixture. This preview helper never taps Apply.
        XCTAssertFalse(app.buttons["keypad-check-button"].exists)
        wait("A complete imported theme and inspected fixture did not enable Apply") {
            self.applyButton.exists && self.applyButton.isEnabled && self.applyButton.isHittable
        }
        verifyToolbarApply(enabled: true)
        capture(screenshot + "-enabled-toolbar-apply-fixture")
        let buttonImage = XCTAttachment(screenshot: applyButton.screenshot())
        buttonImage.name = screenshot + "-enabled-toolbar-apply-button"
        buttonImage.lifetime = .keepAlways
        add(buttonImage)
    }

    private func verifyRestoreIsLastAction(_ screenshot: String) {
        XCTAssertTrue(form.exists, "The Passcode Theme form is missing")
        let footerTop = app.staticTexts["keypad-ui-harness"].frame.minY
        let viewport = form.frame
        XCTAssertLessThanOrEqual(viewport.maxY, footerTop,
                                 "The harness disclaimer must not overlay the editor's scroll viewport")
        for _ in 0..<8 {
            form.swipeUp()
            guard restoreButton.exists else { continue }
            let frame = restoreButton.frame
            if frame.minY >= navigationBar.frame.maxY && frame.maxY <= viewport.maxY {
                form.swipeUp()
                if abs(restoreButton.frame.minY - frame.minY) < 1 { break }
            }
        }
        XCTAssertTrue(restoreButton.exists, "Restore must remain reachable at the bottom of the form")
        XCTAssertEqual(restoreButton.label, "Restore original passcode theme")
        let restoreFrame = restoreButton.frame
        XCTAssertGreaterThanOrEqual(restoreFrame.minY, navigationBar.frame.maxY)
        XCTAssertLessThanOrEqual(restoreFrame.maxY, viewport.maxY,
                                 "The complete Restore row must be visible inside the editor")
        XCTAssertLessThanOrEqual(restoreFrame.maxY, footerTop,
                                 "The harness disclaimer must not cover any part of Restore")
        let laterButtons = form.descendants(matching: .button).allElementsBoundByIndex.filter {
            $0.exists && $0.frame.width > 0 && $0.frame.height > 0 && $0.frame.minY > restoreFrame.maxY + 1
        }
        XCTAssertTrue(laterButtons.isEmpty,
                      "Restore must be the final Form action; lower controls: " + laterButtons.map(\.label).joined(separator: ", "))
        capture(screenshot + "-restore-last-action")
    }

    private func dialogButton(in dialog: XCUIElement, identifier: String, label: String) -> XCUIElement {
        let actions = dialog.descendants(matching: .button).matching(identifier: identifier)
        wait("The dialog action is missing: " + label) { actions.count > 0 }
        // Native alerts and confirmation popovers expose a Button wrapper
        // around the actual Button with the same identifier and frame. Resolve
        // the inner match for both state checks and taps to avoid ambiguity.
        let action = actions.element(boundBy: actions.count - 1)
        XCTAssertEqual(action.label, label)
        XCTAssertTrue(action.isEnabled)
        return action
    }

    private func confirmOperation(_ label: String, identifier: String, message: String) {
        let dialog = app.sheets.firstMatch
        let explanation = dialog.staticTexts.matching(NSPredicate(format: "label == %@", message)).firstMatch
        XCTAssertTrue(explanation.waitForExistence(timeout: 15), "The operation confirmation did not appear")
        dialogButton(in: dialog, identifier: identifier, label: label).tap()
    }

    private func applyImportedTheme() {
        wait("Apply did not become available") { self.applyButton.isEnabled && self.applyButton.isHittable }
        applyButton.tap()
        confirmOperation("Apply", identifier: "keypad-confirm-apply",
                         message: "Facet will save the existing key artwork, replace it with the imported images, and read the files back to verify the write.")
    }

    private func verifyOptionalRefreshFeedback(_ resultPrefix: String) {
        XCTAssertTrue(operationAlert.waitForExistence(timeout: 15), "The successful operation did not present feedback")
        let result = operationAlert.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", resultPrefix)).firstMatch
        XCTAssertTrue(result.exists, "The alert must identify the successful verified operation")
        let conditional = operationAlert.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "If the previous artwork is still visible")).firstMatch
        XCTAssertTrue(conditional.exists, "Refresh must be described as conditional, not required")
        _ = dialogButton(in: operationAlert, identifier: "keypad-refresh-springboard", label: "Refresh SpringBoard")
        _ = dialogButton(in: operationAlert, identifier: "keypad-refresh-later", label: "Later")
        XCTAssertEqual(operationAlert.buttons.matching(NSPredicate(format: "label == %@", "OK")).count, 0,
                       "Successful artwork operations should offer Refresh SpringBoard and Later")
    }

    private func dismissFeedbackForLater(expectedRefreshRequests: Int) {
        dialogButton(in: operationAlert, identifier: "keypad-refresh-later", label: "Later").tap()
        wait("Later did not dismiss the feedback") { !self.operationAlert.exists }
        XCTAssertEqual(fixtureStatus.value as? String, String(expectedRefreshRequests),
                       "Choosing Later must not call the SpringBoard refresh callback")
    }

    func testEnglishLightCancelReopenAndPASSTHM() {
        launch(language: "en", style: "light")
        openPicker()
        pickerCancel.tap()
        wait("Files did not close after Cancel") { !self.pickerCancel.exists || !self.pickerCancel.isHittable }
        XCTAssertFalse(success.exists, "Cancelling a picker fabricated an import result")
        selectFile("FacetSample.passthm", screenshot: "EN-light-system-Files")
        verifyImport("FacetSample.passthm", screenshot: "EN-light")
        verifyEnabledApplyPreview("EN-light")
        verifyRestoreIsLastAction("EN-light")
    }

    func testEnglishDarkZIPFromFiles() {
        launch(language: "en", style: "dark")
        selectFile("FacetLocal.zip")
        verifyImport("FacetLocal.zip", screenshot: "EN-dark")
        verifyEnabledApplyPreview("EN-dark")
        verifyRestoreIsLastAction("EN-dark")
    }

    func testEnglishFeatureUnderVietnameseLocaleLightPASSTHM() {
        launch(language: "vi", style: "light")
        selectFile("FacetSample.passthm")
        verifyImport("FacetSample.passthm", screenshot: "VI-locale-English-light")
    }

    func testEnglishFeatureUnderVietnameseLocaleDarkInvalidArchiveKeepsEditor() {
        launch(language: "vi", style: "dark")
        selectFile("FacetSample.passthm")
        verifyImport("FacetSample.passthm", screenshot: "VI-locale-English-dark")
        let previousTitle = title.label
        selectFile("FacetBroken.passthm")
        XCTAssertTrue(failure.waitForExistence(timeout: 15), "A failed import did not leave visible error feedback")
        let englishFailure = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Theme import failed")).firstMatch
        XCTAssertTrue(englishFailure.exists, "Failed-import feedback must remain English")
        capture("VI-locale-English-dark-invalid-archive-error")
        scrollTo(count)
        XCTAssertEqual(count.value as? String, "10", "A failed import cleared the previous key images")
        XCTAssertEqual(title.label, previousTitle, "A failed import renamed the previous theme")
        XCTAssertTrue(app.buttons["keypad-remove-button"].exists)
        capture("VI-locale-English-dark-invalid-archive-preserved-preview")
    }

    func testAutomaticInspectionFailureCanRetryWithoutImport() {
        launch(language: "en", style: "light", failFirstCheck: true)
        XCTAssertTrue(importButton.isEnabled, "An inspection failure must not block theme import")
        XCTAssertFalse(app.alerts.firstMatch.exists, "Automatic inspection errors should stay inline")
        scrollTo(retryButton)
        XCTAssertEqual(retryButton.label, "Retry")
        XCTAssertTrue(retryButton.isEnabled, "A failed automatic inspection must offer Retry")
        capture("EN-light-auto-inspection-failure")
        retryButton.tap()
        XCTAssertTrue(checkResult.waitForExistence(timeout: 15), "Retry did not complete the synthetic inspection")
        wait("The recovered automatic inspection left stale failure controls") {
            !self.checkError.exists && !self.retryButton.exists
        }
        verifyToolbarApply(enabled: false)
        XCTAssertTrue(importButton.isEnabled)
        XCTAssertFalse(success.exists, "Retry fabricated an imported theme")
        capture("EN-light-auto-inspection-recovered-no-theme")
    }

    func testSuccessfulApplyAndRestoreOfferOptionalRefresh() {
        launch(language: "en", style: "dark", allowMemoryWrites: true)
        XCTAssertEqual(fixtureStatus.value as? String, "0")
        selectFile("FacetSample.passthm")
        verifyImport("FacetSample.passthm", screenshot: "EN-dark-refresh-feedback")

        applyImportedTheme()
        verifyOptionalRefreshFeedback("Applied and verified 10 key images.")
        capture("EN-dark-successful-apply-optional-refresh")
        dismissFeedbackForLater(expectedRefreshRequests: 0)

        scrollTo(restoreButton)
        XCTAssertTrue(restoreButton.isEnabled, "A successful apply should make its saved artwork available")
        restoreButton.tap()
        confirmOperation("Restore original passcode theme", identifier: "keypad-confirm-restore",
                         message: "This restores the artwork saved before the first Facet apply. It may include a theme applied by EnsWilde or another app.")
        verifyOptionalRefreshFeedback("Restored and verified 10 saved key images.")
        capture("EN-dark-successful-restore-optional-refresh")
        dismissFeedbackForLater(expectedRefreshRequests: 0)

        applyImportedTheme()
        verifyOptionalRefreshFeedback("Applied and verified 10 key images.")
        dialogButton(in: operationAlert, identifier: "keypad-refresh-springboard", label: "Refresh SpringBoard").tap()
        wait("Explicit Refresh did not invoke the callback exactly once") {
            !self.operationAlert.exists && self.fixtureStatus.value as? String == "1"
        }
        XCTAssertEqual(fixtureStatus.value as? String, "1")
    }

    func testFailedApplyNeverOffersRefresh() {
        launch(language: "en", style: "light")
        XCTAssertEqual(fixtureStatus.value as? String, "0")
        selectFile("FacetSample.passthm")
        verifyImport("FacetSample.passthm", screenshot: "EN-light-failed-apply")

        applyImportedTheme()
        XCTAssertTrue(operationAlert.waitForExistence(timeout: 15), "The denied in-memory write did not show an error")
        let error = operationAlert.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "Keypad operation failed.")).firstMatch
        XCTAssertTrue(error.exists, "The failed write must not be reported as success")
        XCTAssertEqual(operationAlert.buttons.matching(NSPredicate(format: "label == %@", "Refresh SpringBoard")).count, 0)
        XCTAssertEqual(operationAlert.buttons.matching(NSPredicate(format: "label == %@", "Later")).count, 0)
        let ok = dialogButton(in: operationAlert, identifier: "keypad-alert-ok", label: "OK")
        capture("EN-light-failed-apply-no-refresh")
        ok.tap()
        wait("The failure alert did not dismiss") { !self.operationAlert.exists }
        XCTAssertEqual(fixtureStatus.value as? String, "0", "A failed operation must never request a refresh")
    }
}
