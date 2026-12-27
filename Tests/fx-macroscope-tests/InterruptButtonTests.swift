import AppKit
import SwiftUI
import Testing

@testable import fx_macroscope

/// The interrupt button is the orange stop sign again (28 Nov), not the raised hand.
struct InterruptButtonTests {
  @Test func theSymbolIsTheStopSignAndTheSystemHasIt() {
    #expect(InterruptButton.symbol == "stop.circle.fill")
    #expect(NSImage(systemSymbolName: InterruptButton.symbol, accessibilityDescription: nil) != nil)
  }

  /// 061834: Esc interrupted (`.cancelAction` is Escape and Command-period both); only
  /// Command-period does now, and the help says so. Deny and a choice card's cancel share it.
  @Test func onlyCommandPeriodInterrupts() {
    #expect(InterruptButton.shortcut.key != KeyboardShortcut.cancelAction.key, "never Escape")
    #expect(InterruptButton.shortcut.key == KeyEquivalent("."))
    #expect(InterruptButton.shortcut.modifiers == .command)
    #expect(InterruptButton.help == "Interrupt (⌘.)")
  }
}
