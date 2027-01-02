import XCTest
@testable import BrowserIsolator

final class ProfilePresentationTests: XCTestCase {
    func testStopAllSkipsPendingStops() {
        XCTAssertEqual(BrowserManager.stopTargets(running: ["p1", "p2"], stopping: ["p1"]), ["p2"])
        XCTAssertTrue(BrowserManager.stopTargets(running: ["p1"], stopping: ["p1"]).isEmpty)
        XCTAssertTrue(BrowserManager.stopTargets(running: [], stopping: []).isEmpty)
    }

    func testMissingDirectoryIsNotAnEmptyDirectory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertNil(BrowserManager.directorySize(at: dir.path))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(BrowserManager.directorySize(at: dir.path), 0)
        try Data([1, 2, 3]).write(to: dir.appendingPathComponent("sample"))
        XCTAssertEqual(BrowserManager.directorySize(at: dir.path), 3)
    }

    @MainActor
    func testProfileLabels() {
        let zh = Localization(language: .zh)
        XCTAssertEqual(zh.format("profile.default_name", 12), "环境 12")
        XCTAssertEqual(zh.profileCount(1), "1 个环境")
        XCTAssertEqual(zh.profileCount(12), "12 个环境")
        XCTAssertEqual(ProfileRow.sizeText(nil, l10n: zh), "未知")
        XCTAssertNotEqual(ProfileRow.sizeText(0, l10n: zh), "未知")
        let en = Localization(language: .en)
        XCTAssertEqual(en.profileCount(1), "1 profile")
        XCTAssertEqual(en.profileCount(2), "2 profiles")
        XCTAssertEqual(en.t("settings.collector_mode"), "Collector")
        XCTAssertEqual(Localization(language: .ja).profileCount(1), "環境 1 件")
    }
}

extension ProfilePresentationTests {
    @MainActor
    func testLastOpenedUsesCalendarDaysAcrossMidnightAndDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        func date(_ day: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour)))
        }
        let now = try date(9, 9)
        let en = Localization(language: .en)
        func display(_ date: Date?) -> String? {
            formatLastOpened(date, l10n: en, now: now, calendar: calendar)
        }
        XCTAssertNil(display(nil))
        XCTAssertEqual(try display(date(7, 23)), "2 days ago")
        XCTAssertEqual(try display(date(8, 23)), "Yesterday")
        XCTAssertEqual(try display(date(9, 0)), "Today")
        XCTAssertEqual(try display(date(10, 12)), "Today")
        XCTAssertEqual(try display(date(3, 23)), "6 days ago")
        XCTAssertEqual(try display(date(2, 23)), "3/2")
    }

    func testDownloadBlocksReinstallationDuringEveryActivePhase() {
        let phases: [DownloadState] = [.fetchingInfo, .downloading(progress: 0.5), .extracting, .verifying]
        XCTAssertTrue(phases.allSatisfy(\.isActive))
        XCTAssertFalse(DownloadState.failed("test").isActive)
        XCTAssertFalse(DownloadState.idle.isActive)
    }

    func testBrowserErrorsAreTranslatedAndKeepDiagnostics() {
        let errors: [BrowserError] = [
            .noAvailablePort(preferred: 41001, range: 10), .downloadFailed("HTTP 404"),
            .unexpectedContent("text/html"), .mountFailed, .missingBundle,
            .invalidExecutable, .missingExecutable, .permissionDenied
        ]
        for error in errors {
            let messages = AppLanguage.allCases.map { error.message(language: $0) }
            XCTAssertEqual(Set(messages).count, AppLanguage.allCases.count)
            XCTAssertFalse(messages.contains { $0.hasPrefix("error.") || $0.contains("%@") })
        }
        XCTAssertTrue(errors[0].message(language: .en).contains("41001–41010"))
        XCTAssertTrue(errors[1].message(language: .ja).contains("HTTP 404"))
        XCTAssertTrue(errors[2].message(language: .zh).contains("text/html"))
    }
}
