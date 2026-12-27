import AppKit
import MacsShared
import MacsSharedSwiftUI
import MicroProtocol
import SwiftUI
import Testing

@testable import fx_macroscope

/// The bars, the filter and the highlights in the standard blue, `StandardBlue` (item 040516,
/// `2026-12-02-standard-blue-design.md`): the usage bars' normal fill in the Pacer's pane and
/// the status strip, the Extra bar's, and the title bar filter's chosen parts. Warning and
/// error keep their orange and red. The screenshot half is `OutsideUsageGaugeSnapshotTests`.
@MainActor
@Suite("Standard blue fills")
struct StandardBlueFillTests {
  @Test func theUsageBarsNormalFillIsTheStandardBlue() {
    #expect(UsageGaugeView.fill(.normal) == .standardBlue)
    #expect(UsageBarView.fill(.normal) == StandardBlue.nsColor)
  }

  @Test func warningAndErrorKeepTheirColours() {
    #expect(UsageGaugeView.fill(.warning) == .orange)
    #expect(UsageGaugeView.fill(.error) == .red)
    #expect(UsageBarView.fill(.warning) == .systemOrange)
    #expect(UsageBarView.fill(.error) == .systemRed)
  }

  @Test func theLineTextStaysGreyAtNormal() {
    #expect(UsageGaugeView.colour(.normal) == .secondary)
    #expect(UsageBarView.colour(.normal) == .secondaryLabelColor)
  }

  @Test func theExtraBarsNormalFillIsTheStandardBlueAndItsGreyStays() {
    #expect(ExtraUsageView.fill(.normal) == .standardBlue)
    #expect(ExtraUsageView.fill(.orange) == .orange)
    #expect(ExtraUsageView.fill(.red) == .red)
    #expect(ExtraUsageView.fill(.grey) != .standardBlue)
  }
}
