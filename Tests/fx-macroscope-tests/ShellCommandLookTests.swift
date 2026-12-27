import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTerminal
import MicroProtocol
import Testing

@testable import fx_macroscope

/// A shell's command on its sidebar row and header (macs-10; fx-agents-arch's
/// `docs/background-tasks-design.md`, S3, S5 and S7): the state marks and words, the age,
/// the help, Copy Command, Stop's enablement, Close's question and the agent row's badge.
@MainActor
@Suite("Shell command look")
struct ShellCommandLookTests {
  private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  private func shell(
    _ state: HarnessShellCommandState?, name: String = "2", text: String = "cargo test",
    started: Date? = nil, status: Int? = nil, queued: Int = 0, uncollected: Int = 0
  ) -> HarnessShell {
    HarnessShell(
      name: name, sandboxed: name != "!", busy: state.map { !$0.hasEnded } ?? false,
      command: state.map {
        HarnessShellCommand(id: "c1", text: text, state: $0, started: started ?? t0, status: status)
      },
      queued: queued, uncollected: uncollected)
  }

  // MARK: Marks and words

  @Test func eachStateHasItsMarkAndWords() {
    let cases: [(HarnessShellCommandState, ShellCommandLook.Mark, String?)] = [
      (.queued, .symbol("clock"), "Queued"),
      (.running, .spinner, nil),
      (.background, .symbol("gearshape"), "Background"),
      (.finished, .symbol("checkmark"), "Done, not collected"),
      (.failed, .symbol("xmark"), "Failed"),
      (.stopped, .symbol("stop.circle"), "Stopped"),
    ]
    for (state, mark, words) in cases {
      let look = ShellCommandLook(shell(state))
      #expect(look.mark == mark, "\(state)")
      #expect(look.words == words, "\(state)")
      #expect(look.text == "cargo test")
      #expect(look.showsAge == (state == .running || state == .background), "\(state)")
      #expect(look.problem == (state == .failed), "\(state)")
      #expect(!look.dimmed)
    }
    #expect(ShellCommandLook(shell(.failed, status: 2)).words == "Exit 2")
  }

  @Test func anIdleShellReadsIdleDimmed() {
    for look in [ShellCommandLook(shell(nil)), ShellCommandLook(nil)] {
      #expect(look.words == "Idle")
      #expect(look.dimmed)
      #expect(look.mark == .none)
      #expect(look.text == nil)
      #expect(!look.showsAge)
    }
  }

  @Test func aBusyShellFromAnOlderHarnessShowsTheSpinnerAlone() {
    let look = ShellCommandLook(HarnessShell(name: "1", busy: true))
    #expect(look.mark == .spinner)
    #expect(look.words == nil)
    #expect(look.text == nil)
    #expect(!look.showsAge)
    #expect(!look.dimmed)
  }

  // MARK: Sleeping (macs-21)

  private func sleeping(
    _ state: HarnessShellCommandState = .running, wakes: Date? = nil
  ) -> HarnessShell {
    HarnessShell(
      name: "2", busy: true,
      command: HarnessShellCommand(id: "c1", text: "fx-sleep 300", state: state, started: t0, wakes: wakes),
      status: .sleeping)
  }

  @Test func aSleepingShellShowsZzzInTheIdleToneWithItsWakeTime() {
    let wakes = t0.addingTimeInterval(300)
    let look = ShellCommandLook(sleeping(wakes: wakes))
    #expect(look.mark == .symbol("zzz"))
    #expect(look.tone == .idle)
    #expect(look.words == ShellCommandLook.sleepingWords(wakes: wakes))
    #expect(look.words?.hasPrefix("Sleeping until ") == true)
    #expect(look.text == "fx-sleep 300")
    #expect(look.showsAge, "the age still shows")
    #expect(!look.dimmed)
    #expect(!look.problem)
    let s = sleeping(wakes: wakes)
    #expect(ShellCommandLook(s).age(of: s, now: t0.addingTimeInterval(4 * 60)) == "4m")
  }

  @Test func theWakeTimeIs24HourInTheMacsZone() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    // 1_800_000_000 is 2027-01-15 08:00:00 UTC.
    #expect(ShellCommandLook.sleepingWords(wakes: t0, timeZone: utc) == "Sleeping until 08:00")
    let sydney = try #require(TimeZone(identifier: "Australia/Sydney"))
    #expect(
      ShellCommandLook.sleepingWords(wakes: t0.addingTimeInterval(35 * 60), timeZone: sydney)
        == "Sleeping until 19:35")
  }

  @Test func aSleepWithNoLengthReadsSleeping() {
    let look = ShellCommandLook(sleeping())
    #expect(look.words == "Sleeping")
    #expect(look.mark == .symbol("zzz"))
    #expect(ShellCommandLook.help(sleeping()) == "fx-sleep 300 · Sleeping")
  }

  @Test func aSleepingBackgroundCommandSleepsToo() {
    #expect(ShellCommandLook(sleeping(.background)).words == "Sleeping")
  }

  @Test func anEndedCommandIsNotSleepingWhateverTheStatusSays() {
    let look = ShellCommandLook(sleeping(.finished))
    #expect(look.mark == .symbol("checkmark"))
    #expect(look.tone == nil)
  }

  @Test func onlyTheSleepingStatusSleeps() {
    for status in WorkerStatus.allCases where status != .sleeping {
      var shell = sleeping()
      shell.status = status
      #expect(ShellCommandLook(shell).mark == .spinner, "\(status)")
      #expect(ShellCommandLook(shell).tone == nil, "\(status)")
    }
  }

  // MARK: The age

  @Test func theAgeIsInWholeMinutes() {
    #expect(ShellCommandLook.age(0) == "<1m")
    #expect(ShellCommandLook.age(59) == "<1m")
    #expect(ShellCommandLook.age(4 * 60 + 30) == "4m")
    #expect(ShellCommandLook.age(72 * 60) == "1h 12m")
    #expect(ShellCommandLook.age(2 * 3600) == "2h")
    #expect(ShellCommandLook.age(27 * 3600 + 59) == "1d 3h")
    #expect(ShellCommandLook.age(48 * 3600) == "2d")
    #expect(ShellCommandLook.age(-5) == "<1m", "a clock that ran back")
  }

  @Test func theAgeShowsOnlyWhileTheCommandRuns() {
    let now = t0.addingTimeInterval(4 * 60)
    for state in HarnessShellCommandState.allCases {
      let s = shell(state)
      let age = ShellCommandLook(s).age(of: s, now: now)
      #expect(age == ((state == .running || state == .background) ? "4m" : nil), "\(state)")
    }
    let old = HarnessShell(name: "1", busy: true)
    #expect(ShellCommandLook(old).age(of: old, now: now) == nil, "no `started` from an older harness")
  }

  // MARK: Help and Copy Command

  @Test func theHelpNamesTheCommandItsStateAndWhatWaits() {
    #expect(ShellCommandLook.help(shell(.running)) == "cargo test · Running")
    #expect(
      ShellCommandLook.help(shell(.background, queued: 2, uncollected: 1))
        == "cargo test · Background · 2 more queued · 1 more waiting to be collected")
    #expect(ShellCommandLook.help(shell(nil)) == "Idle")
    #expect(ShellCommandLook.help(nil) == "")
  }

  @Test func copyCommandCopiesTheFirstLineElseNothing() {
    #expect(ShellCommandLook.copyText(shell(.running, text: "make app")) == "make app")
    #expect(ShellCommandLook.copyText(shell(.running, text: "")) == nil)
    #expect(ShellCommandLook.copyText(shell(nil)) == nil)
    #expect(ShellCommandLook.copyText(nil) == nil)
  }

  @Test func theBadgeAndCloseWords() {
    #expect(ShellCommandLook.badgeHelp(1) == "1 background command")
    #expect(ShellCommandLook.badgeHelp(3) == "3 background commands")
    #expect(ShellCommandLook.closeQuestion("2").hasPrefix("Close "))
    #expect(ShellCommandLook.closeMessage.contains("not yet collected"))
  }

  // MARK: Stop, Close and the badge in the model

  @Test func stopIsSentOnlyWhileTheCommandCanBeStopped() {
    let shells = FolderShells()
    var sent: [ShellInput] = []
    shells.send = { sent.append($0) }
    shells.update([shell(.queued, name: "1"), shell(.finished, name: "2"), shell(nil, name: "3")])
    for name in ["1", "2", "3", "4"] { shells.stop(name) }
    #expect(sent.isEmpty, "queued, ended, idle and unknown: nothing to stop")
    shells.update([shell(.running, name: "1"), shell(.background, name: "!")])
    shells.stop("1")
    shells.stop("!")
    #expect(sent == [.stop(shell: "1", id: "c1"), .stop(shell: "!", id: "c1")])
  }

  @Test func closeAsksFirstWhileACommandRuns() {
    let shells = FolderShells()
    shells.update([
      shell(.running, name: "1"), shell(.background, name: "2"), shell(nil, name: "3"),
      shell(.finished, name: "4"), HarnessShell(name: "!", sandboxed: false, busy: true),
    ])
    shells.update(shells.list + [shell(nil, name: "5", uncollected: 1)])
    #expect(shells.closeNeedsAsking("1"))
    #expect(shells.closeNeedsAsking("2"), "a background command")
    #expect(!shells.closeNeedsAsking("3"))
    #expect(shells.closeNeedsAsking("4"), "ended, its output not collected")
    #expect(shells.closeNeedsAsking("5"), "idle, with output not collected")
    #expect(shells.closeNeedsAsking("!"), "busy, from an older harness")
  }

  @Test func theBadgeCountsTheBackgroundCommands() {
    let shells = FolderShells()
    #expect(shells.backgroundCommandCount == 0)
    shells.update([
      shell(.running, name: "1"), shell(.background, name: "2", uncollected: 1),
      shell(.failed, name: "3"), shell(nil, name: "4"),
    ])
    #expect(shells.backgroundCommandCount == 3)
    shells.update([shell(.running, name: "1")])
    #expect(shells.backgroundCommandCount == 0, "no badge")
  }

  @Test func theModelGivesAnAgentsBadgeCount() throws {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    let ws = URL(fileURLWithPath: "/tmp/shell-look-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    #expect(model.backgroundCommandCount(of: id) == 0)
    pane.shells.update([shell(.background, name: "1"), shell(.stopped, name: "2")])
    #expect(model.backgroundCommandCount(of: id) == 2)
    #expect(model.backgroundCommandCount(of: UUID()) == 0, "an unknown agent")
  }
}
