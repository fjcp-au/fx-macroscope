import AppKit
import MacsShared
import MacsSharedCore
import Testing
import MacsTestSupport

@testable import fx_macroscope

/// The list's row icons at 16 pt, drawn in a real window and saved as
/// `tmp/row-icons-snapshot.png` for a person to judge (item 232958): every row kind on
/// the left, a sample of agent states on the right, and approval, waiting and limited side
/// by side at the foot, where their badges must tell apart. It checks only that something
/// was drawn; the picture is the point. The icons are held still, so the rays show.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideRowIconSnapshotTests {
  static let output = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("tmp/row-icons-snapshot.png")

  private static let width: CGFloat = 240
  private static let height = ListNavigatorController.rowHeight

  /// One of each row kind, as `rowLook` makes them.
  private static var kinds: [ListRowLook] {
    let agent = AgentStatus.idle.look()
    return [
      ListRowLook(name: "fx-agents", icon: .macrospace(.fill), help: "", tint: .blue),
      ListRowLook(name: "fx-macroscope", symbol: SidebarSymbols.microspaceFill, help: "", tint: .blue),
      ListRowLook(name: "docs", symbol: SidebarSymbols.plainFolder, help: ""),
      ListRowLook(name: "Notes", symbol: SidebarSymbols.notesFill, help: "", tint: .blue),
      ListRowLook(name: "README.md", symbol: "doc.text", help: ""),
      ListRowLook(
        name: "plan.md's agent (working)", symbol: SidebarSymbols.agent, help: "",
        rowIcon: AgentStatus.waitingOnAI.look()),
      ListRowLook(
        name: "notes.md's agent (stopping)", symbol: SidebarSymbols.agent, help: "",
        rowIcon: AgentStatus.exiting.look()),
      ListRowLook(name: "engineer (idle)", symbol: "sparkles", help: "", rowIcon: agent),
      ListRowLook(
        name: "older-work (inactive)", symbol: "sparkles", isQuiet: true, help: "",
        rowIcon: AgentStatus.inactive.look(sessionRuns: false)),
      ListRowLook(
        name: "engineer-1 (at its prompt)", symbol: SidebarSymbols.shell, help: "",
        rowIcon: WorkerStatus.idle.look),
      ListRowLook(
        name: "engineer-2 (running)", symbol: SidebarSymbols.shell, help: "",
        rowIcon: WorkerStatus.running.look),
      {
        // The triangle follows the name, as an envelope does (101631).
        var look = ListRowLook(
          name: "unsandboxed", symbol: SidebarSymbols.shell, help: "", rowIcon: WorkerStatus.idle.look)
        look.marks = ListNameMarks(unsandboxed: ListNameMarks.unsandboxedHelp)
        return look
      }(),
      {
        // The star, then the stay-awake cup (013528).
        var look = ListRowLook(name: "lead (stays awake)", symbol: "sparkles", help: "", rowIcon: agent)
        look.marks = ListNameMarks(
          starred: ListNameMarks.starHelp, staysAwake: ListNameMarks.staysAwakeHelp)
        return look
      }(),
      {
        var look = ListRowLook(
          name: "helper (inactive, stays awake)", symbol: "sparkles", isQuiet: true, help: "",
          rowIcon: AgentStatus.inactive.look(sessionRuns: false))
        look.marks = ListNameMarks(staysAwake: ListNameMarks.staysAwakeHelp)
        return look
      }(),
    ]
  }

  /// A sample of an agent's states.
  private static var states: [ListRowLook] {
    let statuses: [AgentStatus] = [
      .needsApproval, .hasQuestion, .pausedTillReset, .pausedForCredit, .failed, .waitingOnAI,
      .compacting, .waitingOnWorker, .stopsAfterTurn, .starting, .idle, .asleep, .pausedByPacer, .stopped,
      .stoppedHasMail, .restarting, .exiting, .exited, .activeElsewhere, .inactive,
    ]
    return statuses.map {
      ListRowLook(
        name: $0.displayName(), symbol: "sparkles", help: "",
        rowIcon: $0.look(sessionRuns: $0 != .inactive && $0 != .exited && $0 != .activeElsewhere))
    }
  }

  @Test func theRowIconsAreDrawnForReview() async throws {
    let still = ListNameCell.iconsStill
    ListNameCell.iconsStill = true
    defer { ListNameCell.iconsStill = still }
    let rows = max(Self.kinds.count, Self.states.count)
    let size = NSSize(width: Self.width * 2 + 24, height: CGFloat(rows + 2) * Self.height + 16)
    let canvas = FlippedView(frame: NSRect(origin: .zero, size: size))
    canvas.wantsLayer = true
    canvas.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
    for (column, looks) in [Self.kinds, Self.states].enumerated() {
      for (row, look) in looks.enumerated() {
        let cell = ListNameCell()
        cell.show(look, isFolder: look.tint == .blue, row: "\(column)-\(row)")
        cell.frame = NSRect(
          x: 8 + CGFloat(column) * (Self.width + 8), y: 8 + CGFloat(row) * Self.height,
          width: Self.width, height: Self.height)
        canvas.addSubview(cell)
      }
    }
    // Approval, a question and a usage limit side by side, bare, at 16 pt.
    let attention: [AgentStatus] = [.needsApproval, .hasQuestion, .pausedTillReset]
    for (index, status) in attention.enumerated() {
      let icon = RowIconView(size: 16)
      icon.look = status.look()
      icon.still = true
      icon.frame = NSRect(
        x: 8 + CGFloat(index) * 24, y: 8 + CGFloat(rows + 1) * Self.height, width: 16, height: 16)
      canvas.addSubview(icon)
    }

    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = canvas
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(400))
    canvas.layoutSubtreeIfNeeded()

    let rep = try #require(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
    canvas.cacheDisplay(in: canvas.bounds, to: rep)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try FileManager.default.createDirectory(
      at: Self.output.deletingLastPathComponent(), withIntermediateDirectories: true)
    try png.write(to: Self.output)
    #expect(png.count > 1000)
    window.close()
  }
}

/// Top-down, so the rows read in order.
private final class FlippedView: NSView {
  override var isFlipped: Bool { true }
}
