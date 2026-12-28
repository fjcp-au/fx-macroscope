import AppKit
import Foundation
import MacsSharedCore
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// A fixed replay through the static transcript, counting the work done (140642): exact on any
/// machine, so a later change that brings work back fails here. It prints each count and the
/// median main-thread CPU time over 5 runs, so a GitHub log holds them. The time is reported,
/// never asserted: runners are noisy.
///
/// Host-only: it needs a real window (the outside suite).
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideReplayBenchmarkTests {
  /// 100 groups of a user line, a call and its result, then one call still running: 301 entries.
  static let groups = 100
  /// Steps after the replay, each one a new entry and so a rebuild pass.
  static let steps = 200
  /// Output steps on the live running call: they add no entry, and each wakes the transcript.
  static let outputSteps = 50

  struct Result {
    var applyRuns: Int
    var callDetailReads: Int
    var latestCallReads: Int
    var cpuSeconds: Double
  }

  static func threadCPU() -> Double {
    var spec = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &spec)
    return Double(spec.tv_sec) + Double(spec.tv_nsec) / 1e9
  }

  static func run() async throws -> Result {
    let fixture = OutsideStaticTranscriptTests.Fixture()
    fixture.show()
    defer { fixture.close() }
    var records: [MicaRecordEntry] = []
    var seq = 0
    func add(_ body: MicaRecordEntry.Body) {
      seq += 1
      records.append(MicaRecordEntry(seq: seq, at: OutsideStaticTranscriptTests.Fixture.at(seq), body: body))
    }
    for group in 1...groups {
      add(.user(text: "user \(group) " + String(repeating: "w", count: 60)))
      add(.toolCall(callID: "c\(group)", tool: "read-file", arguments: [:]))
      add(.toolResult(callID: "c\(group)", tool: "read-file", ok: group % 10 != 0, content: "out", attachments: []))
    }
    add(.toolCall(callID: "running", tool: "read-file", arguments: [:]))
    let transcript = fixture.transcript
    transcript.started()
    var messages: [MicaMessage] = [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: OutsideStaticTranscriptTests.stamp, reason: .start),
    ]
    messages += records.map { MicaMessage.history($0) }
    messages += [.historyDone(omitted: 0), .title(activity: .idle), .prompt(percent: 1, provider: "p", conversation: "c")]
    for message in messages { transcript.apply(.message(message)) }
    try await fixture.settle()
    // A live call, running: its banner opens a row and its output arrives as steps.
    transcript.apply(
      .message(.toolBanner(name: "read-file", args: "", attention: .plain, call: "live")))
    try await fixture.drain()
    WorkCounts.reset()
    let start = threadCPU()
    for step in 1...steps {
      transcript.note("step \(step)")
      try await fixture.drain()
    }
    for step in 1...outputSteps {
      transcript.apply(.message(.toolOutput(call: "live", stream: .stdout, text: "line \(step)\n")))
      try await fixture.drain()
    }
    return Result(
      applyRuns: WorkCounts.applyRuns, callDetailReads: WorkCounts.callDetailReads,
      latestCallReads: WorkCounts.latestCallReads,
      cpuSeconds: threadCPU() - start)
  }

  @Test func aReplayCountsTheTranscriptsWork() async throws {
    var results: [Result] = []
    for _ in 1...5 { results.append(try await Self.run()) }
    let median = results.map(\.cpuSeconds).sorted()[results.count / 2]
    let last = try #require(results.last)
    print(
      "ReplayBenchmark applyRuns=\(last.applyRuns) callDetailReads=\(last.callDetailReads) latestCallReads=\(last.latestCallReads)"
        + " medianCPUSeconds=\(median)")
    // The counts are the baseline; each fix adds its own expected counts below this line.
    #expect(last.applyRuns > 0)
    // M1: ended calls read `callResults`; only the one call with no result asks `callDetail`,
    // once per pass each. The count is exact, so a fix that stops reading it, or a change that brings
    // the scan back, fails here. `latestCallReads` is no longer counted (the code reads no
    // `latestCall`): it stays so the baseline prints its figure.
    // Two tool rows have no result: the replay's last call and the live one.
    #expect(last.callDetailReads == 2 * last.applyRuns)
    #expect(last.latestCallReads == 0)
  }
}
