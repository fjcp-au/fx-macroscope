import Testing

/// One window-driving test outside the sandbox at a time, across suites. Swift Testing runs suites in
/// parallel (`.serialized` orders only a suite's own tests), and the outside suites that
/// put up windows share one app: another suite's window takes a keypress meant for
/// yours, or covers the one you scroll. Each such suite carries `.outsideWindows`, which
/// runs every test of it inside this gate, first come first served.
package actor OutsideWindowGate {
  package static let shared = OutsideWindowGate()

  private var busy = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  package func run(_ body: @Sendable () async throws -> Void) async throws {
    if busy {
      await withCheckedContinuation { waiting.append($0) }
    } else {
      busy = true
    }
    defer {
      if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
    }
    try await body()
  }
}

/// The trait that puts a suite's tests through `OutsideWindowGate`.
package struct OutsideWindowsTrait: SuiteTrait, TestTrait, TestScoping {
  package var isRecursive: Bool { true }

  /// Whether the test starts the app's loop (`OutsideAppRun`) once it holds the gate.
  var startsApp = true

  package func provideScope(
    for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void
  ) async throws {
    // The suite itself, and a test function as a whole, pass straight through: only a
    // running test case holds the gate.
    guard testCase != nil else { return try await function() }
    let startsApp = startsApp
    // The suite is the test's first name component; `scripts/ci-lanes.py --rebalance` sums the lines (124657).
    let suite = test.id.nameComponents.first ?? test.name
    try await OutsideWindowGate.shared.run {
      let start = ContinuousClock.now
      defer {
        let held = start.duration(to: .now).components
        let seconds = Double(held.seconds) + Double(held.attoseconds) / 1e18
        print("gate-held \(suite) \((seconds * 1000).rounded() / 1000)")
      }
      // Under the app's own loop, so a stray stop can't end the run (`OutsideAppRun`).
      // Started inside the gate: the start is a run-loop block that runs `NSApp.run()`, and
      // a test that nests the run loop while it waits (`QuitAfterWaitTests`) would drain
      // it, running the app's loop inside its own wait, which then never ends (122928).
      if startsApp { await OutsideAppRun.start() }
      try await function()
    }
  }
}

extension Trait where Self == OutsideWindowsTrait {
  /// Runs the suite's tests one at a time with every other `.outsideWindows` suite's.
  package static var outsideWindows: Self { OutsideWindowsTrait() }

  /// Runs the suite's tests one at a time with the `.outsideWindows` suites', without
  /// starting the app's loop: for a test that nests the run loop (`QuitAfterWaitTests`).
  package static var aloneWithTheWindowTests: Self {
    var trait = OutsideWindowsTrait()
    trait.startsApp = false
    return trait
  }
}
