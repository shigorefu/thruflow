//
//  ThruFlowUITests.swift
//  ThruFlowUITests
//
//  Created by エドワード on 2026/07/08.
//

import XCTest
#if os(macOS)
import AppKit
#endif

final class ThruFlowUITests: XCTestCase {

#if os(macOS)
    @MainActor
    func testPlayMovesTheVisibleStreamBeforeTheFirstCreditedMinute() async throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                      "The stream is static when Reduce Motion is enabled.")
        let app = XCUIApplication()
        app.launchArguments = ["--demo-data"]
        app.launch()
        defer { app.terminate() }
        let stream = app.descendants(matching: .any).matching(identifier: "flow.stream").firstMatch
        XCTAssertTrue(stream.waitForExistence(timeout: 15))
        app.activate()
        let demoRows = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#demo"))
        XCTAssertTrue(demoRows.firstMatch.waitForExistence(timeout: 10))
        let play = app.buttons["play.fill"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.click()
        XCTAssertTrue(app.buttons["pause.fill"].waitForExistence(timeout: 5))
        // Exclude the one-time transition into focus. The waves must keep moving.
        try await Task.sleep(for: .seconds(1))
        let first = try streamPixels(stream, in: app)
        try await Task.sleep(for: .milliseconds(750))
        let second = try streamPixels(stream, in: app)
        try await Task.sleep(for: .milliseconds(750))
        let third = try streamPixels(stream, in: app)
        for (earlier, later) in [(first, second), (second, third)] {
            let difference = zip(earlier, later).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            XCTAssertGreaterThan(Double(difference) / Double(earlier.count), 1.0)
        }
    }

    @MainActor
    func testFirstCreditedMinuteUsesTheAreaColorBeforeHalfABlock() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo-data"]
        app.launch()
        defer { app.terminate() }
        let streams = app.descendants(matching: .any).matching(identifier: "flow.stream")
        let stream = streams.firstMatch
        XCTAssertTrue(stream.waitForExistence(timeout: 15))
        app.activate()
        let demoRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "#demo")).firstMatch
        XCTAssertTrue(demoRow.waitForExistence(timeout: 10))
        let picker = app.images["chevron.down"].firstMatch
        XCTAssertTrue(picker.exists)
        picker.click()
        let orangeTask = app.popovers.buttons.matching(NSPredicate(format: "label CONTAINS %@", "テスト・運動")).firstMatch
        XCTAssertTrue(orangeTask.waitForExistence(timeout: 5))
        orangeTask.click()
        XCTAssertEqual(streams.count, 1)
        let emptyDescription = try XCTUnwrap(stream.value as? String)
        XCTAssertFalse(emptyDescription.isEmpty)
        let before = try orangePixelFraction(stream, in: app)
        let initial = XCTAttachment(image: NSImage(cgImage: try streamImage(stream, in: app), size: .zero))
        initial.name = "Palette-initial"
        initial.lifetime = .keepAlways
        add(initial)
        app.buttons["play.fill"].click()
        XCTAssertTrue(app.buttons["pause.fill"].waitForExistence(timeout: 5))
        // macOS element screenshots capture pixels from the display. Re-expose
        // the demo window if another app came forward during the real minute.
        try await Task.sleep(for: .seconds(61))
        app.activate()
        let timeout = Date.now.addingTimeInterval(12)
        var observed = before
        while Date.now < timeout {
            observed = try orangePixelFraction(stream, in: app)
            if observed > before + 0.15 { break }
            try await Task.sleep(for: .milliseconds(600))
        }
        let final = XCTAttachment(image: NSImage(cgImage: try streamImage(stream, in: app), size: .zero))
        final.name = "Palette-final"
        final.lifetime = .keepAlways
        add(final)
        let creditedDescription = try XCTUnwrap(stream.value as? String)
        XCTAssertFalse(creditedDescription.isEmpty)
        XCTAssertNotEqual(creditedDescription, emptyDescription)
        XCTAssertGreaterThan(observed, before + 0.15,
                             "Orange coverage before Play: \(before), after a credited minute: \(observed).")
    }

    @MainActor
    private func orangePixelFraction(_ stream: XCUIElement, in app: XCUIApplication) throws -> Double {
        let pixels = try streamPixels(stream, in: app)
        var orange = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let red = Int(pixels[index]), green = Int(pixels[index + 1]), blue = Int(pixels[index + 2])
            if red > green + 5 && green > blue + 5 { orange += 1 }
        }
        return Double(orange) / Double(pixels.count / 4)
    }

    @MainActor
    private func streamPixels(_ stream: XCUIElement, in app: XCUIApplication) throws -> [UInt8] {
        let image = try streamImage(stream, in: app)
        // Only sample the ribbons. The timer, cursor, text overlay and card edges
        // must never be able to make a frozen stream pass this test.
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let center = try XCTUnwrap(image.cropping(to: bounds.insetBy(dx: bounds.width * 0.12, dy: bounds.height * 0.25)))
        let width = 80, height = 20
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        context.interpolationQuality = .high
        context.draw(center, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: pixels, count: width * height * 4))
    }

    @MainActor
    private func streamImage(_ stream: XCUIElement, in app: XCUIApplication) throws -> CGImage {
        XCTAssertEqual(app.images.matching(identifier: "flow.stream").count, 1)
        let frame = stream.frame
        let window = app.windows.containing(.image, identifier: "flow.stream").firstMatch
        var count: UInt32 = 0
        XCTAssertEqual(CGGetActiveDisplayList(0, nil, &count), .success)
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        XCTAssertEqual(CGGetActiveDisplayList(count, &displays, &count), .success)
        displays = Array(displays.prefix(Int(count)))
        let screens = XCUIScreen.screens
        let displayDetails = displays.map { "\($0): \(CGDisplayBounds($0))" }.joined(separator: ", ")
        let details = "Stream: \(frame), window: \(window.frame), displays: [\(displayDetails)], XCTest screens: \(screens.count)"
        let geometry = XCTAttachment(string: details)
        geometry.name = "Stream-capture-geometry"
        add(geometry)
        let valid = !frame.isEmpty && !frame.isNull && !frame.isInfinite && window.frame.contains(frame)
        _ = try XCTUnwrap(valid ? frame : nil, details)
        let containing = displays.filter { CGDisplayBounds($0).contains(frame) }
        let display = try XCTUnwrap(containing.count == 1 ? containing.first : nil,
                                   "Stream must lie wholly on one display. \(details)")
        _ = try XCTUnwrap(screens.count == displays.count ? true : nil, details)
        let screen = CGDisplayBounds(display)
        let mode = try XCTUnwrap(CGDisplayCopyDisplayMode(display), details)
        let rotated = Int(CGDisplayRotation(display)).isMultiple(of: 180) == false
        let pixelWidth = rotated ? mode.pixelHeight : mode.pixelWidth
        let pixelHeight = rotated ? mode.pixelWidth : mode.pixelHeight
        var captured: [Int: CGImage] = [:]
        @MainActor
        func capture(_ index: Int) throws -> CGImage {
            if let image = captured[index] { return image }
            let image = try XCTUnwrap(screens[index].screenshot().image.cgImage(
                forProposedRect: nil, context: nil, hints: nil
            ))
            captured[index] = image
            return image
        }
        let index: Int
        if display == CGMainDisplayID() {
            // The public SDK guarantees that screens[0] is the main display.
            index = 0
        } else if screens.count == 2 {
            index = 1
        } else {
            // Secondary screens have no public display ID. With more than two
            // displays, accept only a unique physical-pixel-size match.
            var matches: [Int] = []
            var sizes: [String] = []
            for candidate in screens.indices.dropFirst() {
                let image = try capture(candidate)
                sizes.append("\(candidate): \(image.width)x\(image.height)")
                if image.width == pixelWidth && image.height == pixelHeight { matches.append(candidate) }
            }
            index = try XCTUnwrap(matches.count == 1 ? matches.first : nil,
                "Cannot uniquely map display \(display) (\(pixelWidth)x\(pixelHeight)) to XCTest screens [\(sizes.joined(separator: ", "))]. \(details)")
        }
        // Capture without a region; subtract the selected display's global
        // origin before cropping to the real stream's AX frame.
        let image = try capture(index)
        _ = try XCTUnwrap(image.width == pixelWidth && image.height == pixelHeight ? image : nil,
                         "Unexpected screenshot size \(image.width)x\(image.height), expected \(pixelWidth)x\(pixelHeight). \(details)")
        XCTAssertEqual(stream.frame, frame, "The stream moved during capture. \(details)")
        let scaleX = CGFloat(image.width) / screen.width
        let scaleY = CGFloat(image.height) / screen.height
        XCTAssertEqual(scaleX, scaleY, accuracy: 0.01, "Screenshot/display aspect mismatch. \(details)")
        let crop = CGRect(x: (frame.minX - screen.minX) * scaleX,
                          y: (frame.minY - screen.minY) * scaleY,
                          width: frame.width * scaleX, height: frame.height * scaleY)
        XCTAssertTrue(CGRect(x: 0, y: 0, width: image.width, height: image.height).contains(crop), details)
        return try XCTUnwrap(image.cropping(to: crop), details)
    }
#endif

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
        // XCUIAutomation Documentation
        // https://developer.apple.com/documentation/xcuiautomation
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            let app = XCUIApplication()
            app.launchArguments = ["--uitesting"]
            app.launch()
        }
    }
}
