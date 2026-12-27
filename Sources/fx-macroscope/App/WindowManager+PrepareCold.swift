import AppKit
import MacroHarness

/// Compacting before a quit or restart (item 133819; fx-agents-arch's
/// `docs/designs/2026-12-11-133819-compact-before-cold-events-design.md`, macs-1).
extension WindowManager {
  /// Asks every window's harness to compact its agents, and returns when they have answered,
  /// at the limit, or on the sheet's Quit Now. With no harness offering it, or with nothing to
  /// compact, it returns at once and shows nothing; while an agent compacts, or
  /// the run takes over a second, the sheet says "Compacting N of M agents before quitting"
  /// (or "Asking agents to compact", or "restarting"). `harnesses` and `sheet`
  /// are the tests' doubles.
  func compactBeforeLeaving(
    restarting: Bool, harnesses: [any PrepareColdHarness]? = nil,
    sheet makeSheet: (@MainActor () -> any PrepareColdSheeting)? = nil
  ) async {
    let harnesses = harnesses ?? models.compactMap(\.windowHarness)
    if prepareColdRun != nil {
      // A Restart during a quit's compaction goes with it, never past it.
      await withCheckedContinuation { prepareColdWaiters.append($0) }
      return
    }
    guard PrepareColdRun.offered(by: harnesses) else { return }
    let sheet = (makeSheet ?? { PrepareColdSheet() })()
    let ending = restarting ? "restarting" : "quitting"
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      let run = PrepareColdRun(
        harnesses: harnesses,
        changed: { run in
          if run.showsSheet {
            sheet.show("\(run.sheetWords) before \(ending)", quitNow: { run.quitNow() })
          } else {
            sheet.close()
          }
        },
        ended: { [weak self] _ in
          sheet.close()
          self?.prepareColdRun = nil
          let waiters = self?.prepareColdWaiters ?? []
          self?.prepareColdWaiters = []
          done.resume()
          for waiter in waiters { waiter.resume() }
        })
      prepareColdRun = run
      run.start()
    }
  }
}

/// The sheet that says agents are compacting, with a Quit Now button.
@MainActor
protocol PrepareColdSheeting: AnyObject {
  /// Shows the sheet, or updates its words; `quitNow` is called when Quit Now is pressed.
  func show(_ words: String, quitNow: @escaping @MainActor () -> Void)
  /// Takes the sheet down, if it is up.
  func close()
}

/// The sheet on the front window: an alert whose only button is Quit Now.
@MainActor
final class PrepareColdSheet: PrepareColdSheeting {
  private var alert: NSAlert?
  private var window: NSWindow?

  func show(_ words: String, quitNow: @escaping @MainActor () -> Void) {
    if let alert {
      alert.messageText = words
      return
    }
    guard let parent = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.orderedWindows.first else {
      quitLog.info("prepare-cold: no window to hold the sheet; it is skipped")
      return
    }
    quitLog.info("prepare-cold: the sheet shows: \(words)")
    let alert = NSAlert()
    alert.messageText = words
    alert.informativeText = "Each agent compacts first, so it starts again small. This takes up to 5 minutes."
    alert.addButton(withTitle: "Quit Now")
    self.alert = alert
    window = parent
    alert.beginSheetModal(for: parent) { [weak self] response in
      guard response == .alertFirstButtonReturn else { return }
      self?.alert = nil
      self?.window = nil
      quitNow()
    }
  }

  func close() {
    guard let alert, let window else { return }
    self.alert = nil
    self.window = nil
    window.endSheet(alert.window, returnCode: .abort)
  }
}
