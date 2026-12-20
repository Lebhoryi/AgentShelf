import XCTest
@testable import AgentShelf

final class AppVersionTests: XCTestCase {
    func testCurrentVersionDoesNotInheritTestRunnerMetadata() {
        if Bundle.main.infoDictionary?["AgentShelfReleaseChannel"] == nil {
            XCTAssertEqual(AppVersion.current.version, "0.1.0")
            XCTAssertTrue(AppVersion.current.localBuild)
        }
    }

    func testDevelopmentBundleVersionAndBuildAreVisible() {
        let version = AppVersion(infoDictionary: [
            "CFBundleShortVersionString": "0.1.0",
            "CFBundleVersion": "2",
            "AgentShelfReleaseChannel": "dev"
        ])
        XCTAssertEqual(version.version, "0.1.0")
        XCTAssertEqual(version.build, "2")
        XCTAssertEqual(version.displayVersion, "v0.1.0-dev")
        XCTAssertEqual(version.detail, "v0.1.0-dev · build 2")
        XCTAssertEqual(version.aboutVersion, "v0.1.0-dev（开发版）")
        XCTAssertTrue(version.development)
        XCTAssertFalse(version.localBuild)
    }

    func testSwiftRunWithoutBundleMetadataIsALocalDevelopmentBuild() {
        let version = AppVersion(infoDictionary: nil)
        XCTAssertEqual(version.displayVersion, "v0.1.0-dev")
        XCTAssertEqual(version.buildDescription, "开发构建")
        XCTAssertTrue(version.development)
        XCTAssertTrue(version.localBuild)
    }

    func testEmptyBundleMetadataUsesDevelopmentFallback() {
        let version = AppVersion(infoDictionary: [
            "CFBundleShortVersionString": "  ",
            "CFBundleVersion": "\n",
            "AgentShelfReleaseChannel": ""
        ])
        XCTAssertEqual(version.detail, "v0.1.0-dev · 开发构建")
        XCTAssertTrue(version.development)
        XCTAssertTrue(version.localBuild)
    }

    func testIncompleteReleaseMetadataFallsBackToDevelopmentBuild() {
        let version = AppVersion(infoDictionary: ["AgentShelfReleaseChannel": "stable"])
        XCTAssertEqual(version.detail, "v0.1.0-dev · 开发构建")
        XCTAssertTrue(version.development)
        XCTAssertTrue(version.localBuild)
    }

    func testExplicitReleaseMetadataKeepsItsVersionAndBuild() {
        let version = AppVersion(infoDictionary: [
            "CFBundleShortVersionString": "0.9.0",
            "CFBundleVersion": "21",
            "AgentShelfReleaseChannel": "stable"
        ])
        XCTAssertEqual(version.displayVersion, "v0.9.0")
        XCTAssertEqual(version.buildDescription, "build 21")
        XCTAssertEqual(version.aboutVersion, "v0.9.0")
        XCTAssertFalse(version.development)
        XCTAssertFalse(version.localBuild)
    }
}
