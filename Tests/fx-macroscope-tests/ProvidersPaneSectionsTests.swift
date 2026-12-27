import Testing

@testable import fx_macroscope

/// The Providers pane's sections (fx-agents-arch's
/// `docs/2026-11-30-macroscope-providers-screen-design.md`, macs-a): the choices first, then
/// the two that show only sometimes, each under its own title.
@Suite struct ProvidersPaneSectionsTests {
  @Test func theChoicesAlwaysShowFirst() {
    #expect(ProvidersPaneSections.shown(extra: false, emergency: false) == [.claudeCode, .defaultProvider])
  }

  @Test func extraUsageAndEmergencyFollowTheChoices() {
    #expect(
      ProvidersPaneSections.shown(extra: true, emergency: true)
        == [.claudeCode, .defaultProvider, .extra, .emergency])
  }

  @Test func eachSometimesSectionShowsOnItsOwn() {
    #expect(ProvidersPaneSections.shown(extra: true, emergency: false) == [.claudeCode, .defaultProvider, .extra])
    #expect(
      ProvidersPaneSections.shown(extra: false, emergency: true) == [.claudeCode, .defaultProvider, .emergency])
  }

  @Test func eachSectionKeepsItsTitle() {
    #expect(
      ProvidersPaneSection.allCases.map(\.title)
        == ["Claude Code accounts", "Global default provider", "Extra usage and balance", "Emergency"])
  }
}
