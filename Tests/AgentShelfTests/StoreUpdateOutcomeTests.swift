import XCTest
@testable import AgentShelf

@MainActor
final class StoreUpdateOutcomeTests: XCTestCase {
    private func installed(_ version: String) -> AgentState {
        .installed(Detection(path: "/tmp/pi", version: version, source: .other, link: ""))
    }

    private func agent(_ kind: AgentKind = .custom) -> Agent {
        var value = Agent(kind)
        value.name = kind == .pi ? "Pi" : "Fixture"
        return value
    }

    private func result(_ status: Int32 = 0, _ output: String = "", timedOut: Bool = false) -> RunResult {
        RunResult(status: status, output: output, timedOut: timedOut)
    }

    func testMatchingReleaseConfirmsNoopAndNewerReleaseOverridesSuccess() async {
        let current = Store.updateOutcome(agent: agent(.antigravity), before: installed("1.6.1"),
                                          after: installed("1.6.1"), result: result(), latest: "1.6.1")
        XCTAssertFalse(current.needsAttention)
        XCTAssertTrue(current.detail.contains("已是最新"))
        let outdated = Store.updateOutcome(agent: agent(.pi), before: installed("1.0.0"),
                                           after: installed("1.1.0"), result: result(), latest: "1.2.0")
        XCTAssertTrue(outdated.needsAttention)
        let hermes = Store.updateOutcome(agent: agent(.hermes), before: installed("1.0.0"),
                                         after: installed("1.0.0"), result: result(0, "✓ Already up to date."))
        XCTAssertFalse(hermes.needsAttention)
    }

    func testVersionChangeConfirmsUpdate() async {
        let outcome = Store.updateOutcome(
            agent: agent(), before: installed("0.0.0-dev-test.1"), after: installed("0.0.0-dev-test.2"), result: result()
        )
        XCTAssertFalse(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("检测到版本变化"))
        XCTAssertTrue(outcome.detail.contains("0.0.0-dev-test.1 → 0.0.0-dev-test.2"))
    }

    func testUnchangedVersionWithoutNoopEvidenceNeedsAttention() async {
        let outcome = Store.updateOutcome(
            agent: agent(), before: installed("0.0.0-dev-test.1"), after: installed("0.0.0-dev-test.1"), result: result()
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("没有变化"))
    }

    func testUnknownVersionIsNeverTreatedAsAChange() async {
        let outcome = Store.updateOutcome(
            agent: agent(), before: installed("版本未知"), after: installed("0.0.0-dev-test.2"), result: result()
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("有效版本"))
    }

    func testPiNoopOutputWithVersionIsReportedAsAlreadyCurrent() async {
        let outcome = Store.updateOutcome(
            agent: agent(.pi), before: installed("1.10.0"), after: installed("1.10.0"),
            result: result(0, "Pi is already up to date (v1.10.0)")
        )
        XCTAssertFalse(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.localizedCaseInsensitiveContains("最新版本"))
        XCTAssertTrue(outcome.detail.contains("未发生升级"))
    }

    func testPiNoopEvidenceDoesNotValidateAnUnknownBaseline() async {
        let outcome = Store.updateOutcome(
            agent: agent(.pi), before: installed("版本未知"), after: installed("1.10.0"),
            result: result(0, "Pi is already up to date (v1.10.0)")
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("无法确认更新是否生效"))
    }

    func testPiCannotUseGenericDependencyNoopMessageAsSuccess() async {
        let outcome = Store.updateOutcome(
            agent: agent(.pi), before: installed("1.10.0"), after: installed("1.10.0"),
            result: result(0, "dependency is already up to date")
        )
        XCTAssertTrue(outcome.needsAttention)
    }

    func testNoopMessageDoesNotMaskAnUnreadableFinalVersion() async {
        let outcome = Store.updateOutcome(
            agent: agent(.pi), before: installed("1.10.0"), after: .error("fixture failure"),
            result: result(0, "Pi is already up to date (v1.10.0)")
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("无法确认更新是否生效"))
    }

    func testOtherAgentCannotUsePiNoopMessageAsSuccess() async {
        let outcome = Store.updateOutcome(
            agent: agent(.custom), before: installed("0.0.0-dev-test.1"), after: installed("0.0.0-dev-test.1"),
            result: result(0, "Pi is already up to date")
        )
        XCTAssertTrue(outcome.needsAttention)
    }

    func testFailedCommandRemainsFailureEvenIfVersionChanged() async {
        let outcome = Store.updateOutcome(
            agent: agent(), before: installed("0.0.0-dev-test.1"), after: installed("0.0.0-dev-test.2"),
            result: result(42, "partial update", timedOut: false)
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("退出码 42"))
    }

    func testPiNoopOutputMatchingIsCaseInsensitive() async {
        let outcome = Store.updateOutcome(
            agent: agent(.pi), before: installed("1.10.0"), after: installed("1.10.0"),
            result: result(0, "PI IS ALREADY UP TO DATE (v1.10.0)")
        )
        XCTAssertFalse(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("未发生升级"))
    }

    func testMissingFinalStateCannotConfirmUpdate() async {
        let outcome = Store.updateOutcome(
            agent: agent(), before: installed("0.0.0-dev-test.1"), after: nil, result: result()
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("更新后 无法读取"))
    }

    func testTimeoutCannotBeReportedAsAlreadyCurrent() async {
        let outcome = Store.updateOutcome(
            agent: agent(.pi), before: installed("1.10.0"), after: installed("1.10.0"),
            result: result(124, "Pi is already up to date", timedOut: true)
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("操作超时"))
    }

    func testBaselineDetectionErrorRetainsItsReason() async {
        let outcome = Store.updateOutcome(
            agent: agent(), before: .error("fixture baseline probe failed"),
            after: installed("0.0.0-dev-test.2"), result: result()
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("更新前 检测失败（fixture baseline probe failed）"))
        XCTAssertTrue(outcome.detail.contains("更新后 0.0.0-dev-test.2"))
    }

    func testFinalDetectionErrorRetainsItsReason() async {
        let outcome = Store.updateOutcome(
            agent: agent(), before: installed("0.0.0-dev-test.1"),
            after: .error("fixture final probe failed"), result: result()
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("更新前 0.0.0-dev-test.1"))
        XCTAssertTrue(outcome.detail.contains("更新后 检测失败（fixture final probe failed）"))
    }

    func testBothDetectionErrorsRetainTheirIndividualReasons() async {
        let outcome = Store.updateOutcome(
            agent: agent(), before: .error("fixture baseline connection refused"),
            after: .error("fixture final connection timed out"), result: result()
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("更新前 检测失败（fixture baseline connection refused）"))
        XCTAssertTrue(outcome.detail.contains("更新后 检测失败（fixture final connection timed out）"))
    }

    func testMissingBaselineCommandIsDescribedExplicitly() async {
        let outcome = Store.updateOutcome(
            agent: agent(), before: .missing, after: installed("0.0.0-dev-test.2"), result: result()
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("更新前 未找到命令"))
        XCTAssertTrue(outcome.detail.contains("更新后 0.0.0-dev-test.2"))
    }

    func testMissingFinalCommandIsDescribedExplicitly() async {
        let outcome = Store.updateOutcome(
            agent: agent(), before: installed("0.0.0-dev-test.1"), after: .missing, result: result()
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("更新前 0.0.0-dev-test.1"))
        XCTAssertTrue(outcome.detail.contains("更新后 未找到命令"))
    }

    func testCommandFailureRetainsDetectionErrorAndMissingCommand() async {
        let outcome = Store.updateOutcome(
            agent: agent(), before: .error("fixture baseline shell unavailable"), after: .missing,
            result: result(42)
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("退出码 42"))
        XCTAssertTrue(outcome.detail.contains("更新前 检测失败（fixture baseline shell unavailable）"))
        XCTAssertTrue(outcome.detail.contains("更新后 未找到命令"))
    }

    func testTimeoutWithZeroExitStatusCannotConfirmVersionChange() async {
        let outcome = Store.updateOutcome(
            agent: agent(), before: installed("0.0.0-dev-test.1"), after: installed("0.0.0-dev-test.2"),
            result: result(0, "fixture update output", timedOut: true)
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("操作超时"))
        XCTAssertFalse(outcome.detail.contains("检测到版本变化"))
    }

    func testTimeoutWithZeroExitStatusCannotBeReportedAsAlreadyCurrent() async {
        let outcome = Store.updateOutcome(
            agent: agent(.pi), before: installed("1.10.0"), after: installed("1.10.0"),
            result: result(0, "Pi is already up to date (v1.10.0)", timedOut: true)
        )
        XCTAssertTrue(outcome.needsAttention)
        XCTAssertTrue(outcome.detail.contains("操作超时"))
        XCTAssertFalse(outcome.detail.contains("未发生升级"))
    }

}
