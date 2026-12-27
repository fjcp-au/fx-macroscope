import Foundation
import MacsShared
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The greyed lines a transcript row's right-click menu opens with (`StaticRowInfo`): when
/// it happened (scopekit's `TurnUsage.menuTitle`, with the weekday), the turn's usage on its
/// last row (its end time said once), the shell a command ran in.
struct StaticRowInfoTests {
  private let sydney = TimeZone(identifier: "Australia/Sydney")!
  /// 2026-11-26 13:42:07+11:00.
  private let at = Date(timeIntervalSince1970: 1_795_660_927)

  private func row(_ line: TranscriptLine, hover: String?) -> TranscriptRow {
    TranscriptRow(id: "3", entry: 3, kind: .line(line), hover: hover)
  }

  private let command = TranscriptLine(
    label: "shell", detail: "ls", action: .goToShell(shell: "2", run: "h1"))

  /// The hover's form: the time without the weekday.
  private var stamp: String { TurnUsage.stamp(at, in: sydney) }
  /// The menu's form: the time with the weekday.
  private var menuStamp: String { TurnUsage.menuStamp(at, in: sydney) }

  @Test func aRowSaysWhenItHappenedWithItsWeekday() {
    let note = row(TranscriptLine(label: "note", detail: "x"), hover: stamp)
    #expect(StaticRowInfo.lines(of: note, at: at, timeZone: sydney) { _ in nil } == [menuStamp])
    #expect(menuStamp == "2026-11-26 13:42:07+11:00 (Thu)")
  }

  /// A turn's last row: its hover is the usage, said under the time, without repeating the
  /// end time when that is the row's own second.
  @Test func aTurnsLastRowAddsItsUsageWithoutItsEndTime() {
    let usage = row(TranscriptLine(label: "note", detail: "x"), hover: "1.2k in · 300 out · \(stamp)")
    #expect(
      StaticRowInfo.lines(of: usage, at: at, timeZone: sydney) { _ in nil }
        == [menuStamp, "1.2k in · 300 out"])
  }

  /// An end time of another second is not the row's own, so the usage keeps it.
  @Test func aUsageEndingAtAnotherSecondKeepsItsTime() {
    let later = TurnUsage.stamp(at.addingTimeInterval(5), in: sydney)
    let hover = "1.2k in · 300 out · \(later)"
    let last = row(TranscriptLine(label: "note", detail: "x"), hover: hover)
    #expect(StaticRowInfo.lines(of: last, at: at, timeZone: sydney) { _ in nil } == [menuStamp, hover])
  }

  @Test func aDividerOrARowWithNoTimeSaysNothing() {
    #expect(StaticRowInfo.lines(of: row(TranscriptLine(label: "note"), hover: nil), at: nil) { _ in nil } == [])
    let divider = TranscriptRow(id: "4", entry: 4, kind: .divider("attached 07:52"))
    #expect(StaticRowInfo.lines(of: divider, at: at) { _ in nil } == [])
  }

  @Test func aCommandNamesItsShellByItsLabel() {
    let lines = StaticRowInfo.lines(of: row(command, hover: stamp), at: at, timeZone: sydney) {
      $0 == "2" ? "build" : nil
    }
    #expect(lines == [menuStamp, "shell build"])
  }

  /// A shell with no label, or one gone, is named by its derived name.
  @Test func aShellWithNoLabelIsItsDerivedName() {
    #expect(
      StaticRowInfo.lines(of: row(command, hover: nil), at: nil) { _ in nil } == ["shell sandboxed-2"])
  }
}
