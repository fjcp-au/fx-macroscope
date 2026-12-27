import Testing

@testable import fx_macroscope

/// The human's "grey out, don't hide" (v1.46.0): what stands in, and says why, where a
/// control used to vanish.
@MainActor
@Suite("Greyed out, not hidden")
struct GreyedOutTests {
  @Test func theMoverLabelHasAPlaceholderUntilItsVersionComes() {
    #expect(MacromailPaneView.moverLabel(nil) == "fx-macromail —")
    #expect(MacromailPaneView.moverLabel("1.2.3") == "fx-macromail 1.2.3")
  }

  @Test func theShareButtonSaysWhyItIsGreyedOut() {
    #expect(NavbarView.noShareNote(hasMacroSpace: false).contains("macrospace's window"))
    #expect(NavbarView.noShareNote(hasMacroSpace: true).contains("harness"))
  }

  @Test func aGoneFavouriteSaysWhy() {
    #expect(!NavbarView.folderGoneNote.isEmpty)
  }
}
