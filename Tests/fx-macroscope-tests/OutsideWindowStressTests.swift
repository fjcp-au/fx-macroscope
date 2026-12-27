import AppKit
import MacroHarness
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope
import MacsModel

/// The whole window under stress (fx-agents-arch backlog 20261124110443, after the overflow
/// bug 20261124095213): a real window, made as the app makes one, with everything long at
/// once: 60 agents with very long names in microspaces with very long names, long progress
/// labels, a long resume queue, and the quit wait's banner naming them all. Each part must
/// stay inside the window: the window keeps its size, its content asks for no more than it
/// has, and every part on screen (the accessibility tree, down to each scroll area, whose
/// content may scroll) lies inside the window's frame. `TextLimitsTests` checks each
/// limited view alone; this catches the next unbounded view wherever it is. Outside the
/// sandbox, like every window test.
///
/// The agents' panes are the test's fakes (`FakeSessionPane`, an empty view), so what a real
/// pane draws (the transcript, the composer, the pane's own header) is not stressed here;
/// the sidebar, the banners, the resume queue's views and the deck around the panes are.
/// The sidebar is in its `standard` view (Files), the one the app shows until scki-1 brings
/// the others back; the others join when it does.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideWindowStressTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  static let size = NSSize(width: 1000, height: 700)
  static let long = String(repeating: "an-agent-with-a-very-long-name-", count: 6)
  static let huge = String(repeating: "a very long progress label that goes on ", count: 60)
  static let hugeWord = String(repeating: "x", count: 3000)

  /// A window made as the app makes one, its macrospace full of long things.
  private func stressedWindow() throws -> (WindowManager, AppModel, NSWindow) {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.installRealSpawn()
    manager.makeQuiet()
    let entry = try #require(manager.newWindow())
    let model = entry.model
    let window = try #require(entry.window)
    window.setContentSize(Self.size)

    let now = Date()
    let root = "/fx-agents-\(Self.long)"
    let microspaces = (0..<6).map { "\(root)/group-\($0)-\(Self.long)/repo-\($0)-\(Self.long)" }
    var conversations: [String: [Conversation]] = [:]
    for (m, path) in microspaces.enumerated() {
      conversations[path] = (0..<10).map { n in
        Conversation(
          id: "2026-11-28-12\(m)\(n)00+1100-\(n == 0 ? Self.hugeWord : Self.long)\(m)-\(n)",
          lastActive: now.addingTimeInterval(Double(-(m * 10 + n)) * 60), lock: .free)
      }
    }
    model.openTestMacrospace(root, microspaces: microspaces, conversations: conversations)

    // Every agent running, each with a long progress label (one a word that can't wrap).
    var names: [String] = []
    for microspace in model.store.microspaces {
      for (n, row) in model.store.sessions(in: microspace.id).enumerated() {
        _ = model.startConversation(row.id)
        model.store.recordProgress(
          row.id,
          HarnessAgentProgress(done: n, total: 10, label: n == 1 ? Self.hugeWord : Self.huge))
        names.append(row.title)
      }
    }
    #expect(names.count == 60, "60 agents: \(names.count)")

    // A long resume queue, every entry with a long name and a long reason.
    let harness = WindowHarness(root: URL(fileURLWithPath: root)) { _, deliver in
      FakeConnection(deliver: deliver)
    }
    model.windowHarness = harness
    harness.resumeQueue.connect { _ in }
    let states = ["starting", "queued", "held", "limited", "failed", "skipped"]
    let entries = (0..<40).map { n in
      let state = states[n % states.count]
      return
        #"{"microspace":"ms/\#(n)","stamp":"2026-11-19-143000+1100","name":"\#(Self.long)\#(n)","address":"ms/\#(Self.long)\#(n)","why":"mid-turn","state":"\#(state)","reason":"\#(Self.huge)","detail":"\#(Self.huge)"}"#
    }
    harness.resumeQueue.receive(
      payload:
        #"{"type":"resume-queue","state":"running","entries":[\#(entries.joined(separator: ","))]}"#
    )
    #expect(model.showsResuming, "the resume strip is up")

    // The quit wait's banner, waiting on every agent.
    manager.quitWait = TurnsWait(names: names, look: { names }, done: { _ in })

    // An agent shown, with its progress, in the app's sidebar view.
    model.setAgentFilter(.standard)
    if let first = model.store.microspaces.first.flatMap({ model.store.sessions(in: $0.id).first }) {
      model.store.select(first.id)
    }
    return (manager, model, window)
  }

  /// Every accessibility element of `element` on screen, not descending into scroll areas
  /// (their content scrolls, so may lie past the window), each with its role and label.
  private func elements(of element: Any, depth: Int = 0) -> [(String, NSRect)] {
    guard depth < 40, let element = element as? NSAccessibilityProtocol else { return [] }
    let role = element.accessibilityRole()?.rawValue ?? "?"
    let label = element.accessibilityLabel() ?? element.accessibilityTitle() ?? ""
    let frame = element.accessibilityFrame()
    var found = [("\(role) \(label.prefix(60))", frame)]
    if role == NSAccessibility.Role.scrollArea.rawValue { return found }
    for child in element.accessibilityChildren() ?? [] { found += elements(of: child, depth: depth + 1) }
    return found
  }

  /// The deepest views that ask, on their own, for more than `limit` of width, so a failure
  /// names the culprit; scroll views are measured but not entered.
  private func tooWide(_ view: NSView, limit: CGFloat, depth: Int = 0) -> [String] {
    guard depth < 40, view.fittingSize.width > limit + 1 else { return [] }
    let deeper =
      view is NSScrollView ? [] : view.subviews.flatMap { tooWide($0, limit: limit, depth: depth + 1) }
    return deeper.isEmpty ? ["\(type(of: view)) \(view.fittingSize.width)"] : deeper
  }

  /// The window's column split, the first split view under `view`.
  private func firstSplit(_ view: NSView) -> NSSplitView? {
    if let split = view as? NSSplitView { return split }
    for sub in view.subviews { if let found = firstSplit(sub) { return found } }
    return nil
  }

  /// Waits, at most `limit`, until `ready` holds and the window's accessibility tree has
  /// stopped changing (the same elements on two looks in a row): drawn and laid out.
  private func settled(
    _ window: NSWindow, _ what: String, limit: Duration = .seconds(5),
    ready: () -> Bool = { true }
  ) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + limit
    var last: [String]?
    while clock.now < deadline {
      try await Task.sleep(for: .milliseconds(100))
      guard ready(), let content = window.contentView else { continue }
      content.layoutSubtreeIfNeeded()
      let now = elements(of: content).map { "\($0.0) \($0.1)" }
      if now == last, !now.isEmpty { return }
      last = now
    }
    Issue.record("\(what): the window didn't settle within \(limit)")
  }

  /// Checks every part of `window` stays inside it.
  private func expectEverythingInside(_ window: NSWindow, _ what: String) throws {
    let content = try #require(window.contentView)
    content.layoutSubtreeIfNeeded()
    #expect(
      window.contentRect(forFrameRect: window.frame).size == Self.size,
      "\(what): the window kept its size: \(window.frame.size)")
    let fitting = content.fittingSize
    #expect(
      fitting.height <= Self.size.height + 1,
      "\(what): the content asks for \(fitting), the window has \(Self.size)")
    // Width, column by column: a split view's own fitting width counts the widths it keeps
    // for its columns (held above the fitting size's priority), not what they hold, so it
    // reads more than the window however little the columns ask (1181 pt, 30 Nov).
    if let split = firstSplit(content) {
      for column in split.arrangedSubviews where !column.isHidden {
        let width = column.frame.width
        #expect(
          column.fittingSize.width <= width + 1,
          "\(what): a column asks for \(column.fittingSize.width), it has \(width); too wide: \(tooWide(column, limit: width))")
      }
    } else {
      #expect(
        fitting.width <= Self.size.width + 1,
        "\(what): the content asks for \(fitting), the window has \(Self.size); too wide: \(tooWide(content, limit: Self.size.width))")
    }
    let bounds = window.frame.insetBy(dx: -1, dy: -1)
    for (name, frame) in elements(of: content) where !frame.isEmpty {
      #expect(bounds.contains(frame), "\(what): \(name) at \(frame) is outside \(window.frame)")
    }
  }

  @Test func everythingLongAtOnceStaysInsideTheWindow() async throws {
    let (_, model, window) = try stressedWindow()
    window.orderFront(nil)
    try await settled(window, "an agent shown") {
      window.isVisible && model.store.selectedSession != nil
    }
    try expectEverythingInside(window, "an agent shown")

    // The resume queue's own view, every row long.
    model.selectResuming()
    try await settled(window, "the resume queue shown") { model.macroWindow.isResumingSelected }
    try expectEverythingInside(window, "the resume queue shown")
    window.close()
  }
}
