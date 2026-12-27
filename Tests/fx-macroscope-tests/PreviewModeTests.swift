import AppKit
import Foundation
import Testing

@testable import fx_macroscope

/// The debug build's preview mode (122002): its arguments and its catalogue.
@MainActor
struct PreviewModeTests {
  @Test func aPreviewRunsOnlyWhenAScreenIsNamed() {
    #expect(PreviewMode(arguments: [:]) == nil)
    #expect(PreviewMode(arguments: ["PreviewScreen": ""]) == nil)
    #expect(PreviewMode(arguments: ["PreviewScreen": 3]) == nil)
    #expect(PreviewMode(arguments: ["PreviewScreen": "transcript"])?.screen == "transcript")
  }

  @Test func theCatalogueMakesItsScreensAndRefusesOthers() {
    #expect(PreviewScreens.names.contains("transcript"))
    #expect(PreviewScreens.make("transcript") != nil)
    #expect(PreviewScreens.make("no-such-screen") == nil)
  }

  @Test func theDebugBuildIsNotTheInstalledApp() {
    #expect(DevBuild.isDev(bundleID: "au.fjcp.fx-macroscope.dev"))
    #expect(!DevBuild.isDev(bundleID: "au.fjcp.fx-macroscope1"))
  }
}
