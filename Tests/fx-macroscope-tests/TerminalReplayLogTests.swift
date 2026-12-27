import Foundation
import Testing

@testable import MacsTerminal

/// The replay log a late view of a folder shell starts from (`FolderShells`).
struct TerminalReplayLogTests {
  @Test func chunksGrowThenStartAgain() {
    var log = TerminalReplayLog(cap: 1 << 20)
    log.sized(rows: 24, cols: 80)
    log.append(Data("a".utf8))
    log.append(Data("b".utf8))
    #expect(log.entries == [.size(rows: 24, cols: 80), .bytes(Data("ab".utf8))])
    log.append(Data(count: TerminalReplayLog.chunk))
    log.append(Data("c".utf8))
    #expect(log.entries.count == 3, "a full chunk ends; the next starts")
    #expect(log.byteCount == 3 + TerminalReplayLog.chunk)
  }

  @Test func aSizeReplacesOneWithNothingBetween() {
    var log = TerminalReplayLog()
    log.sized(rows: 24, cols: 80)
    log.sized(rows: 30, cols: 100)
    log.append(Data("x".utf8))
    log.sized(rows: 40, cols: 120)
    #expect(
      log.entries == [
        .size(rows: 30, cols: 100), .bytes(Data("x".utf8)), .size(rows: 40, cols: 120),
      ])
  }

  @Test func pastTheCapTheOldestGoAndTheReplayStartsWithAReset() {
    let chunk = TerminalReplayLog.chunk
    var log = TerminalReplayLog(cap: 2 * chunk)
    log.sized(rows: 24, cols: 80)
    log.append(Data(repeating: 65, count: chunk))
    log.sized(rows: 30, cols: 100)
    log.append(Data(repeating: 66, count: chunk))
    #expect(!log.isTrimmed)
    log.append(Data(repeating: 67, count: chunk))
    #expect(log.isTrimmed)
    #expect(log.byteCount <= 2 * chunk)
    #expect(
      log.entries.first == .size(rows: 30, cols: 100), "the size the kept bytes were written at")
    #expect(log.replay.first == .bytes(Data("\u{1B}c".utf8)))
    log.clear()
    #expect(log.entries.isEmpty && !log.isTrimmed && log.byteCount == 0)
  }
}
