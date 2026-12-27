import AppKit
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// A file's View and Edit bar is the Tabs bar itself (the Finder tabs design, step 6): the
/// AppKit `PanelTabStrip` in a small representable, a tab per kind the file is open in.
@MainActor
@Suite("File tab bar")
struct FileTabBarTests {
  private func files(in root: URL) -> [ViewerSession] {
    let harness = WindowHarness(root: root) { _, deliver in
      WindowHarnessTests.FakeConnection(deliver: deliver)
    }
    let handles: [HarnessFileSession] = [
      HarnessViewer(harness: harness, location: root.path, path: "plan.md"),
      HarnessEditor(harness: harness, location: root.path, path: "plan.md"),
    ]
    return handles.map {
      ViewerSession(microspaceID: root.path, path: "plan.md", rootURL: root, handle: $0)
    }
  }

  /// The strip `FileTabBar` draws, laid out in a hosting view.
  private func laidOut(
    _ files: [ViewerSession], front: ViewerSession.Kind,
    select: @escaping (ViewerSession.Kind) -> Void = { _ in }
  ) throws -> (NSView, PanelTabStrip) {
    let host = NSHostingView(
      rootView: VStack(spacing: 0) {
        FileTabBar(files: files, front: front, select: select)
        Color.clear
      })
    host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    host.layoutSubtreeIfNeeded()
    let strip = try #require(Self.first(PanelTabStrip.self, in: host))
    strip.layoutSubtreeIfNeeded()
    return (host, strip)
  }

  @Test func aFilesBarHoldsViewAndEdit() throws {
    let scratch = try ScratchDir()
    let files = files(in: scratch.url)
    let (host, strip) = try laidOut(files, front: .editor)
    #expect(strip.frame.height == ColumnHeaderLook.height)
    #expect(strip.frame.width == 400)
    let titles = strip.tabViews.map(\.titleView.stringValue)
    #expect(titles == files.map { PanelTabBar.fileTitle(of: $0, among: files) })
    #expect(titles == ["View", "Edit"])
    #expect(strip.tabViews.map(\.isSelected) == [false, true])
    strip.tearDown()
    _ = host
  }

  @Test func aPressOnEditCallsItsSelect() throws {
    let scratch = try ScratchDir()
    var selected: [ViewerSession.Kind] = []
    let (host, strip) = try laidOut(files(in: scratch.url), front: .viewer) {
      selected.append($0)
    }
    let edit = try #require(strip.tabViews.last)
    #expect(edit.accessibilityPerformPress())
    #expect(selected == [.editor])
    strip.tearDown()
    _ = host
  }

  private static func first<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    if let view = view as? T { return view }
    for subview in view.subviews {
      if let found = first(type, in: subview) { return found }
    }
    return nil
  }
}
