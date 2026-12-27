import Foundation
import MacroHarness
import MacsTestSupport
import Testing

/// 115728: what a harness's reader thread autoreleases goes as it reads, not when the
/// harness exits (fx-scopekit 25.5.2's pool per pass, 115727). The real reader, over a
/// shell that prints lines to stderr and then waits: each line autoreleases a probe on
/// the reader's thread, as `availableData` and the JSON decoding do. The footprint is no
/// measure of this (scki found it swing from 0 to 8 GB for one input); the probes are.
struct HarnessReaderMemoryTests {
  @Test func theReaderFreesWhatALineAutoreleasesWhileItRuns() async throws {
    let scratch = try ScratchDir()
    let lines = 1000
    let file = scratch.url.appendingPathComponent("lines")
    try Data((0..<lines).map { "line \($0)\n" }.joined().utf8).write(to: file)
    let released = Counter()
    let seen = Counter()
    let exited = Counter()
    let process = HarnessProcess(
      executable: URL(fileURLWithPath: "/bin/sh"),
      // The lines to stderr, then a wait on stdin: the readers run on until `close`.
      arguments: ["-c", #"cat "$0" >&2; cat >/dev/null"#, file.path]
    ) { event in
      switch event {
      case .stderr:
        _ = Unmanaged.passRetained(Probe(released)).autorelease()
        seen.increment()
      case .exited: exited.increment()
      case .message: break
      }
    }
    try process.start()
    try await Self.wait(seconds: 30) { seen.value == lines }
    // Room for the pass that handed on the last line to end.
    _ = try? await Self.wait(seconds: 2) { released.value == lines }
    let freed = released.value
    print("MEASURE: \(freed) of \(lines) objects autoreleased on the reader freed while it runs")
    process.close()
    try await Self.wait(seconds: 30) { exited.value == 1 }
    #expect(freed == lines)
  }

  private struct TimedOut: Error {}

  private static func wait(seconds: Double, until done: () -> Bool) async throws {
    let end = Date().addingTimeInterval(seconds)
    while !done() {
      guard Date() < end else { throw TimedOut() }
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
  }

  private final class Probe {
    private let released: Counter
    init(_ released: Counter) { self.released = released }
    deinit { released.increment() }
  }
}
