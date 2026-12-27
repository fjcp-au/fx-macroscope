import Foundation
import MacroHarness
import MacsModel
import MacsShared
import MicroProtocol
import Testing

@testable import fx_macroscope

/// 070947: a viewer panel redraws on each new reading, not on a change of `seq`, so a
/// viewer restarted at `seq` 1 (or a frozen `seq` with new data) is still drawn.
@MainActor
struct ViewerRedrawOnReadingTests {
  private func viewer() -> ViewerSession {
    let root = URL(fileURLWithPath: "/tmp/viewer-redraw-reading")
    let harness = WindowHarness(root: root) { _, deliver in
      WindowHarnessTests.FakeConnection(deliver: deliver)
    }
    let handle = harness.viewer(location: root.path, path: "plan.md")
    return ViewerSession(microspaceID: root.path, path: "plan.md", rootURL: root, handle: handle)
  }

  private func model() -> AppModel {
    WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
      .makeModel()
  }

  private func chunk(_ text: String, seq: Int) -> ViewerEvent {
    let data = Data(text.utf8)
    return .content(
      ViewerContentChunk(
        seq: seq, path: "plan.md", mediaType: "text/markdown", size: data.count,
        sha256: "sha-\(text)", data: data))
  }

  private func file(of viewer: ViewerSession) throws -> ViewerFile {
    try #require(viewer.document.file)
  }

  @Test func twoReadingsWithOneSeqAreBothDrawn() throws {
    let viewer = viewer()
    let view = MarkdownViewerView(viewer: viewer, controls: ViewerControls(), model: model())
    viewer.document.take(chunk("# One", seq: 1))
    view.update(file: try file(of: viewer), isSelected: false)
    viewer.document.take(chunk("# Two", seq: 1))
    view.update(file: try file(of: viewer), isSelected: false)
    #expect(view.redraws == 2)
    view.tearDown()
  }

  @Test func theSameReadingIsDrawnOnce() throws {
    let viewer = viewer()
    let view = MarkdownViewerView(viewer: viewer, controls: ViewerControls(), model: model())
    viewer.document.take(chunk("# One", seq: 1))
    view.update(file: try file(of: viewer), isSelected: false)
    view.update(file: try file(of: viewer), isSelected: false)
    #expect(view.redraws == 1)
    view.tearDown()
  }
}

/// 130245: a load of the page (Reload included) asks the toolbox to read the file again.
@MainActor
struct ViewerReloadReadsDiskTests {
  @Test func loadingThePageSendsARefresh() async {
    let document = ViewerDocument(prefix: "t")
    var sent: [ViewerInput] = []
    document.send = { sent.append($0) }
    let url = ViewerWeb.url(ofDocument: "plan.svg")
    _ = await WebViewerView.answer(url, from: document, at: "plan.svg")
    let refreshes = sent.filter { if case .refresh = $0 { true } else { false } }
    #expect(refreshes.count == 1)
  }
}
