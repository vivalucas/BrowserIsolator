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
