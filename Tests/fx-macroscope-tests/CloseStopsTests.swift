import Foundation
import Testing

@testable import fx_macroscope

/// The stops a close's wait sets and lifts (Close When Their Turns End, item 040533;
/// fx-agents-arch's `docs/2026-12-06-quit-and-close-when-turns-end-design.md`, macs-3): every
/// active agent is stopped but one already stopped, and only the wait's own stops are lifted.
@MainActor
struct CloseStopsTests {
  /// What the fakes heard, and which agents a session still runs.
  final class Heard {
    var stops: [String] = []
    var carryOns: [String] = []
    var running: Set<String> = []
  }

  let alpha = AgentSubject.session(UUID())
  let beta = AgentSubject.session(UUID())
  let gamma = AgentSubject.session(UUID())

  /// Stops alpha, beta and gamma, except that `alreadyStopped` can't be stopped (it has a
  /// stop) and `noAddress` has no address.
  private func stops(
    _ heard: Heard, alreadyStopped: AgentSubject? = nil, noAddress: AgentSubject? = nil
  ) -> CloseStops {
    let all = [(alpha, "code/alpha"), (beta, "code/beta"), (gamma, "code/gamma")]
    let name = { (subject: AgentSubject) in all.first { $0.0 == subject }?.1 }
    return CloseStops(
      agents: all.map(\.0), canStop: { $0 != alreadyStopped },
      address: { $0 == noAddress ? nil : name($0) }, stop: { heard.stops.append($0) },
      runs: { name($0).map(heard.running.contains) ?? false },
      carryOn: { heard.carryOns.append($0) })
  }

  @Test func everyActiveAgentIsStoppedButOneAlreadyStopped() {
    let heard = Heard()
    let held = stops(heard, alreadyStopped: beta)
    #expect(heard.stops == ["code/alpha", "code/gamma"])
    #expect(held.stopped.map(\.subject) == [alpha, gamma])
  }

  @Test func anAgentWithNoAddressIsNotStopped() {
    let heard = Heard()
    let held = stops(heard, noAddress: gamma)
    #expect(heard.stops == ["code/alpha", "code/beta"])
    #expect(held.stopped.map(\.address) == ["code/alpha", "code/beta"])
  }

  @Test func cancelLiftsOnlyTheWaitsOwnStops() {
    let heard = Heard()
    let held = stops(heard, alreadyStopped: beta)
    held.liftAll()
    #expect(heard.carryOns == ["code/alpha", "code/gamma"], "beta's stop was the human's, not the wait's")
  }

  @Test func theCloseLiftsTheStopsOfAgentsGoneInactive() {
    let heard = Heard()
    heard.running = ["code/alpha"]
    let held = stops(heard)
    held.liftGone()
    #expect(
      heard.carryOns == ["code/beta", "code/gamma"],
      "a running agent's stop goes with its session; an inactive one's mark stays")
  }

  @Test func theStopsAreLiftedOnce() {
    let heard = Heard()
    let held = stops(heard)
    held.liftAll()
    held.liftAll()
    held.liftGone()
    #expect(heard.carryOns == ["code/alpha", "code/beta", "code/gamma"])
    #expect(held.stopped.isEmpty)
  }
}
