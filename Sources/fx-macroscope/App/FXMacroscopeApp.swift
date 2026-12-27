import AppKit
import FXLog
import MacroHarness
import MacsModel
import MacsSharedCore

/// The entry point: a plain AppKit application. AppKit owns the app, the menu bar and the
/// windows, each with an AppKit split view root (`MainSplitViewController`, made by
/// `WindowManager.spawnWindow`). There is deliberately no SwiftUI `App`/`WindowGroup`:
/// a SwiftUI scene owns the menu bar and rebuilds it at will, which made the File menu
/// vanish or go stale depending on the launch route, and made the scene's first window
/// subtly different from every later one (see docs/hard-won-knowledge.md).
@main
enum FXMacroscopeMain {
  /// `NSApplication.delegate` is weak; this keeps the delegate alive for the process.
  @MainActor private static var delegate: AppDelegate?

  @MainActor static func main() {
    // `--check-data`: report what saved data this version can't read, then exit; no
    // window, no side effects (the installer runs it on the new binary before switching).
    if CommandLine.arguments.dropFirst().contains("--check-data") {
      let findings = DataCheck.findings()
      FileHandle.standardOutput.write(Data(DataCheck.report(findings).utf8))
      exit(DataCheck.exitStatus(findings))
    }
    // `-CPUFixtureRows N`: the sampling fixture runs in the app's place (`CPUFixture`), before
    // anything of the app's own is made or read.
    if let fixture = CPUFixture.launch { CPUFixtureApp.run(fixture) }
    // `-CPUListRows N`: the quiet-minute list fixture of 103735 (`CPUListFixture`).
    if let fixture = CPUListFixture.launch { CPUListFixtureApp.run(fixture) }
    // The debug build (`DevBuild`) is a fixture (`-CPUFixtureRows`, `-CPUListRows`) or a preview
    // (`-PreviewScreen NAME`, 122002) and nothing else: never a second app beside the installed one, on its macrospaces and
    // its agents.
    if DevBuild.isRunning {
      if let preview = PreviewMode.launch { PreviewApp.run(preview) }
      FileHandle.standardError.write(
        Data(
          "fx-macroscope: the debug build runs only as a sampling fixture (-CPUFixtureRows N or -CPUListRows N) or a preview (-PreviewScreen NAME)\n"
            .utf8))
      exit(64)
    }
    let app = NSApplication.shared
    // The same check at launch: unreadable data stops the app, which moves, rewrites and
    // deletes nothing (fresh-install design).
    let findings = DataCheck.findings()
    if !findings.isEmpty { refuseToStart(findings) }
    startLogging()
    do {
      ProtocolPane.slowAfter = try ComposerSlowAfter.resolve()
    } catch {
      refuse(title: "FXMacroscope can't start without a setting", detail: String(describing: error))
    }
    let delegate = AppDelegate()
    Self.delegate = delegate
    app.delegate = delegate
    app.run()
  }
}

extension FXMacroscopeMain {
  /// Starts the log file (`logs/fx-macroscope/` under the suite's state folder; macs-19), at
  /// the level `AppLogLevel` chooses. An unknown level stops the app, naming it; a folder
  /// that can't be made only goes to stderr, and the app runs on with no log file.
  @MainActor private static func startLogging() {
    let level: LogLevel
    do {
      level = try AppLogLevel.resolve(
        arguments: CommandLine.arguments, environment: ProcessInfo.processInfo.environment,
        config: AppLogLevel.configValue())
    } catch {
      refuse(
        title: "FXMacroscope can't start with that log level",
        detail: String(describing: error)
          + "\n\nCheck `--log-level`, `FX_LOG_LEVEL` and `[macroscope] log-level` in "
          + "~/.config/fx-agents/macrospace.toml.")
    }
    do {
      try LogCenter.start(program: AppLogLevel.program, level: level, subsystem: AppLogLevel.subsystem)
    } catch {
      FileHandle.standardError.write(Data("fx-macroscope: no log file: \(error)\n".utf8))
      return
    }
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    FXLog.Logger(category: "app").info("FXMacroscope \(version) started, level \(level.word)")
  }

  /// Stops the app before it starts: the reason on stderr and in an alert, then exit 64
  /// (a usage error).
  @MainActor private static func refuse(title: String, detail: String) -> Never {
    FileHandle.standardError.write(Data("fx-macroscope: \(detail)\n".utf8))
    let alert = NSAlert()
    alert.alertStyle = .critical
    alert.messageText = title
    alert.informativeText = detail
    alert.addButton(withTitle: "Quit")
    NSApplication.shared.setActivationPolicy(.regular)
    NSApplication.shared.activate()
    alert.runModal()
    exit(64)
  }

  /// Names each file the app can't read, on stderr and in an alert, and exits: the
  /// installer archives them, and safe mode (fx-microscope) is the way back if it doesn't.
  @MainActor private static func refuseToStart(_ findings: [DataCheck.Finding]) -> Never {
    FileHandle.standardError.write(Data(DataCheck.report(findings).utf8))
    let alert = NSAlert()
    alert.alertStyle = .critical
    alert.messageText = "FXMacroscope can't read its saved data"
    alert.informativeText =
      findings.map { "\($0.path): \($0.reason)" }.joined(separator: "\n")
      + "\n\nNothing was changed. Install the current release with fx-agents-install, which "
      + "archives what this version can't read, or use fx-microscope's safe mode."
    alert.addButton(withTitle: "Quit")
    // Before `app.run()` the app isn't active, and the alert could open behind other windows.
    NSApplication.shared.setActivationPolicy(.regular)
    NSApplication.shared.activate()
    alert.runModal()
    exit(1)
  }
}

/// A yes/no question a modal alert can put: title, detail, and the confirming button.
protocol ConfirmableQuestion {
  var title: String { get }
  var message: String { get }
  var confirmButton: String { get }
}

extension StopSessionQuestion: ConfirmableQuestion {}
extension RestartSessionQuestion: ConfirmableQuestion {}
extension NestMacroSpaceQuestion: ConfirmableQuestion {}
extension StopLiftQuestion: ConfirmableQuestion {}

/// Puts `question` to the human as a modal alert; true when he confirms. Always `runModal`,
/// never a sheet spun in a manual run loop — inside `applicationShouldTerminate` that
/// spin runs in the wrong mode and beach-balls (the 1.7.0 save-sheet bug).
@MainActor
func confirmModal(_ question: some ConfirmableQuestion) -> Bool {
  let alert = NSAlert()
  alert.alertStyle = .warning
  alert.messageText = question.title
  alert.informativeText = question.message
  alert.addButton(withTitle: question.confirmButton)
  alert.addButton(withTitle: "Cancel")
  return alert.runModal() == .alertFirstButtonReturn
}

/// Quit's question (`EndQuestion.quit`), as a modal alert, for the reason `confirmModal`
/// is one. Its first button is the default (Return).
@MainActor
func askEnd(_ question: EndQuestion) -> EndAnswer {
  let alert = endAlert(question)
  return answer(to: question, alert.runModal())
}

/// Close's question (`EndQuestion.close`), as a sheet on the closing `window`; `answered`
/// hears the answer, once the sheet has gone. With no window (none to hang it on), a modal
/// alert.
@MainActor
func askEndSheet(
  _ question: EndQuestion, on window: NSWindow?, answered: @escaping @MainActor (EndAnswer) -> Void
) {
  let alert = endAlert(question)
  guard let window else {
    answered(answer(to: question, alert.runModal()))
    return
  }
  alert.beginSheetModal(for: window) { response in
    // On the main queue's next turn: an answer that closes the window asks AppKit to close
    // it again, which it may refuse while the sheet still counts as attached (item 133305).
    let chosen = answer(to: question, response)
    DispatchQueue.main.async { MainActor.assumeIsolated { answered(chosen) } }
  }
}

@MainActor
private func endAlert(_ question: EndQuestion) -> NSAlert {
  let alert = NSAlert()
  alert.alertStyle = .warning
  alert.messageText = question.title
  alert.informativeText = question.message
  for button in question.buttons { alert.addButton(withTitle: button.title) }
  return alert
}

private func answer(to question: EndQuestion, _ response: NSApplication.ModalResponse) -> EndAnswer {
  let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
  return question.buttons.indices.contains(index) ? question.buttons[index].answer : .cancel
}

/// Context-menu › Restart: whether to end the live session so a fresh one resumes it.
@MainActor
func confirmRestart(_ question: RestartSessionQuestion) -> Bool { confirmModal(question) }

/// Stop Session (or closing a microspace): whether to end the named session(s).
@MainActor
func confirmSessionEnd(_ question: StopSessionQuestion) -> Bool { confirmModal(question) }

/// New Macrospace…: whether to nest a macrospace in (or around) another.
@MainActor
func confirmNest(_ question: NestMacroSpaceQuestion) -> Bool { confirmModal(question) }
