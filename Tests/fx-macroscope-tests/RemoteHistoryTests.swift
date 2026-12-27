import Foundation
import MacroHarness
import MicroProtocol
import Testing

@testable import fx_macroscope

/// A remote microspace's file-agent pane reads an asleep conversation's history through
/// `conversation-history` (v1.119.0; mitp `docs/browse.md`), page by page, oldest last
/// fetched and first shown.
@Suite struct RemoteHistoryTests {
  /// A client whose "harness" answers `conversation-history` from two canned pages.
  final class FakeHarness: @unchecked Sendable {
    private let lock = NSLock()
    private var _asked: [[String: Any]] = []
    var asked: [[String: Any]] { lock.withLock { _asked } }
    var client: HarnessClient!

    init(refuseWith reason: String? = nil) {
      client = HarnessClient(
        write: { [unowned self] line in
          guard
            let object = try? JSONSerialization.jsonObject(with: Data(line.utf8))
              as? [String: Any],
            let req = object["req"] as? String
          else { return }
          lock.withLock { _asked.append(object) }
          let reply: String
          if let reason {
            reply = #"{"type":"browse-refused","req":"\#(req)","reason":"\#(reason)","message":"no"}"#
          } else if object["before"] == nil {
            reply =
              #"{"type":"history-page","req":"\#(req)","conversation":"c","before":"c3","more":true,"entries":[{"kind":"user","seq":3,"at":"2026-11-14T06:10:00+11:00","text":"three"},{"kind":"user","seq":4,"at":"2026-11-14T06:10:05+11:00","text":"four"}]}"#
          } else {
            reply =
              #"{"type":"history-page","req":"\#(req)","conversation":"c","more":false,"entries":[{"kind":"user","seq":1,"at":"2026-11-14T06:05:09+11:00","text":"one"},{"kind":"user","seq":2,"at":"2026-11-14T06:05:20+11:00","text":"two"}]}"#
          }
          DispatchQueue.global().async { [unowned self] in client.receive(line: reply) }
        },
        deliver: { _ in })
    }
  }

  private func texts(_ outputs: [MicaOutput]) -> [String] {
    outputs.compactMap { output in
      guard case .message(.history(let entry)) = output else { return nil }
      return "\(entry.seq)"
    }
  }

  @Test func pagesJoinOldestFirstAndBracketedAsAReplay() async throws {
    let harness = FakeHarness()
    let outputs = await FileConversationHistory.outputs(
      conversation: "c", microspace: "ms", via: harness.client, pageSize: 2)
    #expect(texts(outputs) == ["1", "2", "3", "4"])
    guard case .message(.historyBegin(_, let reason, _)) = try #require(outputs.first) else {
      Issue.record("no history-begin first")
      return
    }
    #expect(reason == .request)
    guard case .message(.historyDone(let omitted)) = try #require(outputs.last) else {
      Issue.record("no history-done last")
      return
    }
    #expect(omitted == 0)
    #expect(harness.asked.count == 2)
    #expect(harness.asked[1]["before"] as? String == "c3")
    #expect(harness.asked[0]["microspace"] as? String == "ms")
  }

  @Test func aRefusalOrNoConversationGivesNoHistory() async throws {
    let harness = FakeHarness()
    let refused = FakeHarness(refuseWith: "not-found")
    let none = await FileConversationHistory.outputs(
      conversation: "c", microspace: nil, via: refused.client)
    #expect(none.isEmpty)
    let nothing = await FileConversationHistory.outputs(
      conversation: nil, microspace: nil, via: harness.client)
    #expect(nothing.isEmpty)
    #expect(harness.asked.isEmpty)
  }
}
