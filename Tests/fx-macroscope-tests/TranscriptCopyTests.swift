import AppKit
import MicroProtocol
import Testing
import MacsTestSupport

@testable import fx_macroscope

/// Copy Whole Transcript: the Edit menu's coordinator (per-window registry, own
/// target and validation — the PasteCoordinator pattern) and the text it copies —
/// the saved entries' substance, not what the rows summarize. Serialized (the one
/// shared pasteboard), and outside the sandbox: the sandbox denies the general pasteboard
/// service — a test that writes it fails there; green via swift-test-outside.
@MainActor
@Suite(.serialized, .enabled(if: outsideTestsEnabled, "writes the real pasteboard; run via swift-test-outside"))
struct TranscriptCopyTests {
  private func window() -> NSWindow {
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    return window
  }

  /// A private pasteboard per test run: the general board is global state the
  /// terminal's outside tests also write, and concurrent writers would race. A named
  /// board outlives the process, so every test starts from a cleared one.
  private var board: NSPasteboard {
    NSPasteboard(name: NSPasteboard.Name("fxma-transcript-copy-tests"))
  }

  init() { board.clearContents() }

  @Test func anUnregisteredWindowDisablesTheItemAndCopiesNothing() {
    let coordinator = TranscriptCopyCoordinator.shared
    let item = NSMenuItem(title: "Copy Whole Transcript", action: #selector(TranscriptCopyCoordinator.copyWholeTranscript(_:)), keyEquivalent: "")
    item.target = coordinator

    let unregistered = window()
    defer { unregistered.orderOut(nil) }
    #expect(!coordinator.canCopy(in: unregistered), "a window with no provider: the item greys out")

    coordinator.copy(from: unregistered, board: board)
    #expect(board.string(forType: .string) == nil, "nothing went on the board")
  }

  @Test func theRegisteredWindowIsTheOneThatAnswers() throws {
    let coordinator = TranscriptCopyCoordinator.shared
    let first = window()
    let second = window()
    defer { first.orderOut(nil); second.orderOut(nil) }
    coordinator.wire({ "first's transcript" }, to: first)
    coordinator.wire({ "second's transcript" }, to: second)

    #expect(coordinator.canCopy(in: second))
    #expect(!coordinator.canCopy(in: window()), "a third window, never registered")
    coordinator.copy(from: second, board: board)
    #expect(board.string(forType: .string) == "second's transcript", "the KEY window's provider answers — two documents never cross-deliver")
  }

  @Test func forgettingRemovesTheWindowRegistration() throws {
    let coordinator = TranscriptCopyCoordinator.shared
    let window = window()
    defer { window.orderOut(nil) }
    coordinator.wire({ "gone soon" }, to: window)
    coordinator.forget(window: window)
    #expect(!coordinator.canCopy(in: window))
  }

  @Test func anEmptyGrabChangesNothing() throws {
    let coordinator = TranscriptCopyCoordinator.shared
    let window = window()
    defer { window.orderOut(nil) }
    coordinator.wire({ "" }, to: window)
    TranscriptCopyCoordinator.putOnPasteboard("previous contents", board: board)
    coordinator.copy(from: window, board: board)
    #expect(board.string(forType: .string) == "previous contents", "an empty grab copies nothing")
  }

  /// The text copied is the transcript's substance: the whole walk, gate line included.
  @Test func copiedTextIsTheWholeTranscriptsSubstance() {
    let pane = ProtocolPane()
    pane.transcript.started()
    pane.receive(.message(.testPrompt()))
    pane.submit("do the thing")
    pane.receive(.message(.entry(MicaRecordEntry(seq: 1, at: "t", body: .user(text: "do the thing")))))
    pane.receive(.message(.answer(text: "done, cleanly")))
    pane.receive(.message(.testPrompt()))

    let text = pane.transcriptText
    #expect(text.contains("› do the thing"), "the submission's full text")
    #expect(text.contains("done, cleanly"))
    #expect(text.contains("Approve?") == false, "no gate is open: no decision line")
    #expect(TranscriptCopyCoordinator.putOnPasteboard(text, board: board))
    #expect(board.string(forType: .string) == text)
  }
}
