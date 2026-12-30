import AppKit
import Observation
import SwiftUI

/// A protocol session's conversation in AppKit (AppKit 3, item 113357): the transcript
/// (`TranscriptContainerView`, held directly, no hosting view over it), a line, and below it
/// the bottom bar: whatever MICA is waiting for, the composer at its prompt or a card for an
/// approval or a question.
///
/// The transcript and the bar are siblings: an `NSScrollView` clips to its own frame, so
/// nothing scrolls behind the bar, and the bar growing is a frame change the transcript's
/// pin handles. The bar is still SwiftUI, in an island of its own (`PaneIslandHostingView`)
/// that measures its own height (`AgentPaneBodyState.barHeight`); a later step moves it.
///
/// `show(_:shown:)` swaps the pane in place (a file viewer's agent changing): a new
/// transcript, and the old one saves its place as it goes. Hidden (`shown` false), the
/// transcript does no view work and the composer's footer drops its countdown.
///
/// The bar reads the sidebar's icon size (`AgentPaneBodyState.rowSize`), and the
/// transcript's working cog takes the rows' cog size from it (item 131522).
@MainActor
final class AgentPaneBodyView: NSView {
  private(set) var pane: ProtocolPane
  private var container: TranscriptContainerView
  private let separator = PaneSeparator()
  private let state = AgentPaneBodyState()
  private let bar: PaneIslandHostingView<AgentPaneBottomBar>
  private var isTornDown = false
  /// The last `shown` written to `state`: `show` compares with this, not `state.shown`.
  private var shownWritten: Bool
  /// The working cog's side last given to the transcript: `show` gives it to a new one
  /// without reading `state`, for the same reason as `shownWritten`.
  private var cogSide = StaticWorkingRow.mediumCogSide

  init(pane: ProtocolPane, shown: Bool = true) {
    self.pane = pane
    container = TranscriptContainerView(pane: pane)
    shownWritten = shown
    state.shown = shown
    bar = PaneIslandHostingView(rootView: AgentPaneBottomBar(pane: pane, state: state))
    bar.sizingOptions = []
    super.init(frame: .zero)
    // Since macOS 14 a view draws outside its bounds unless it clips (item 104658).
    clipsToBounds = true
    addSubview(container)
    // The rule above the bar is the mockup's (020349 E, `svg:758`).
    separator.color = StaticTranscriptStyle.backgroundRule
    addSubview(separator)
    addSubview(bar)
    container.setShown(shown)
    paneObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in
      guard let self else { return }
      _ = self.state.barHeight
      self.needsLayout = true
    }
    // The agent's own colour arrives with its stamp: draw again then (item 073538).
    paneObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in
      guard let self else { return }
      _ = self.pane.agentColor?()
      self.needsDisplay = true
    }
    paneObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in
      guard let self else { return }
      let side = RowSlot.cog(self.state.rowSize)
      guard side != self.cogSide else { return }
      self.cogSide = side
      self.container.setCogSide(side)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// The transcript now in the pane (tests, and the pane's keyboard).
  var transcriptView: TranscriptContainerView { container }

  /// The bottom bar's island: the composer, or an approval's or a question's card (tests).
  var barView: NSView { bar }

  /// What the body and its bar share (tests: the sidebar's icon size, item 131522).
  var bodyState: AgentPaneBodyState { state }

  /// Shows `pane`, building a new transcript and bar when it is another pane.
  func show(_ pane: ProtocolPane, shown: Bool) {
    if pane !== self.pane {
      self.pane = pane
      container.tearDown()
      container.removeFromSuperview()
      container = TranscriptContainerView(pane: pane)
      container.setCogSide(cogSide)
      addSubview(container, positioned: .below, relativeTo: separator)
      bar.rootView = AgentPaneBottomBar(pane: pane, state: state)
      needsLayout = true
    }
    // Compared with the last write, not read off `state`: the folder pane calls this
    // inside its own observation, and reading `state.shown` there would track it.
    if shownWritten != shown {
      shownWritten = shown
      state.shown = shown
    }
    container.setShown(shown)
  }

  /// The pane is going: the transcript saves its place and stops observing.
  func tearDown() {
    isTornDown = true
    container.tearDown()
  }

  override var isFlipped: Bool { true }

  override func layout() {
    super.layout()
    let width = bounds.width
    let height = bounds.height
    let barHeight = min(max(state.barHeight, 0), height)
    let transcriptHeight = max(0, height - barHeight - 1)
    container.frame = NSRect(x: 0, y: 0, width: width, height: transcriptHeight)
    separator.frame = NSRect(x: 0, y: transcriptHeight, width: width, height: 1)
    bar.frame = NSRect(x: 0, y: transcriptHeight + 1, width: width, height: barHeight)
    if state.paneHeight != height { state.paneHeight = height }
  }

  override func draw(_ dirtyRect: NSRect) {
    // Its bounds, never the dirty rect, which can reach past them (item 104658).
    // The darker stripe of the navigation column, as drawn (item 20261129235407).
    // Tinted with the agent's own colour (item 073538), the plain stripe without one.
    (pane.agentColor?().map(AgentColorLook.background) ?? ColumnsBackground.color).setFill()
    bounds.intersection(dirtyRect).fill()
  }
}

/// What the pane's AppKit body and its SwiftUI bar share.
@MainActor @Observable
final class AgentPaneBodyState {
  /// Whether the pane is on screen (`paneShown` for the bar).
  var shown = true
  /// The bar's own height, as it measured itself; until then a one-line composer's.
  var barHeight: CGFloat = 64
  /// The pane's height, for the question card's cap (`QuestionCap`); 0 until laid out.
  var paneHeight: CGFloat = 0
  /// The sidebar's icon size (System Settings), as the bar reads it: the transcript's
  /// working cog is the rows' cog at this size.
  var rowSize: SidebarRowSize = .medium
}

/// A SwiftUI island inside an AppKit pane (the bottom bar, the shell's column). A subclass,
/// so `ComposerFocus.scope(of:)` passes over it to the pane's root.
final class PaneIslandHostingView<Content: View>: NSHostingView<Content> {}

/// The SwiftUI wrapper where SwiftUI still lays a pane out (a file agent's pane, until
/// macs-5, and tests): the AppKit `AgentPaneBodyView`, swapped in place when the pane
/// changes, hidden with the environment's `paneShown`.
struct AgentPaneBody: NSViewRepresentable {
  let pane: ProtocolPane

  func makeNSView(context: Context) -> AgentPaneBodyView {
    AgentPaneBodyView(pane: pane, shown: context.environment.paneShown)
  }

  func updateNSView(_ view: AgentPaneBodyView, context: Context) {
    view.show(pane, shown: context.environment.paneShown)
  }

  static func dismantleNSView(_ view: AgentPaneBodyView, coordinator: ()) {
    view.tearDown()
  }
}
