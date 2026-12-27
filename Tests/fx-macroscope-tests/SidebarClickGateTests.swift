import AppKit
import Testing

@testable import fx_macroscope

/// Only a click selects a sidebar row (item 20261125012942): a plain click's selection waits
/// for the release, and a drag drops it.
@MainActor
struct SidebarClickGateTests {
  @Test func aSelectionWithNoPressPassesStraightThrough() {
    let gate = SidebarClickGate()
    var applied: [Set<AnyHashable>] = []
    gate.offer(["a"]) { applied.append($0) }
    #expect(applied == [["a"]])
  }

  @Test func aClicksSelectionWaitsForTheRelease() {
    let gate = SidebarClickGate()
    var applied: [Set<AnyHashable>] = []
    gate.press {}
    gate.offer(["a"]) { applied.append($0) }
    gate.offer(["b"]) { applied.append($0) }
    #expect(applied.isEmpty, "held while pressed")
    gate.release()
    #expect(applied == [["b"]], "the last one, once")
    #expect(!gate.isDeferring)
    gate.release()
    #expect(applied == [["b"]])
  }

  @Test func aDragDropsTheSelectionAndPutsTheListsBack() {
    let gate = SidebarClickGate()
    var applied: [Set<AnyHashable>] = []
    var restored = 0
    gate.press {
      restored += 1
      // The list's own selection going back comes through the binding too: not applied.
      gate.offer(["before"]) { applied.append($0) }
    }
    gate.offer(["a"]) { applied.append($0) }
    gate.drag()
    #expect(restored == 1)
    #expect(applied.isEmpty, "a drag selects nothing")
    #expect(!gate.isDeferring)
    gate.offer(["c"]) { applied.append($0) }
    #expect(applied == [["c"]], "and the next selection passes")
  }

  @Test func aReleaseWithNoSelectionChangesNothing() {
    let gate = SidebarClickGate()
    var restored = 0
    gate.press { restored += 1 }
    gate.release()
    gate.drag()
    #expect(restored == 0, "settled already: a late drag does nothing")
  }

  @Test func aHeldPressIsSettledByWhereThePointerWent() {
    let at = NSPoint(x: 100, y: 200)
    let state = SidebarClickFocus.pressState
    #expect(state(at, at, true) == .waiting, "held still: wait, however long")
    #expect(state(at, NSPoint(x: 102, y: 201), true) == .waiting, "a jitter isn't a drag")
    #expect(state(at, at, false) == .click)
    #expect(state(at, NSPoint(x: 102, y: 202), false) == .click, "released within the slop")
    #expect(state(at, NSPoint(x: 110, y: 200), true) == .drag)
    #expect(state(at, NSPoint(x: 100, y: 150), false) == .drag, "a drag ended before the poll")
  }

  @Test func theTrianglesHitAreaIsFoundUnderAClick() {
    let row = NSView()
    let hit = SidebarChevronHitView()
    let inner = NSView()
    row.addSubview(hit)
    hit.addSubview(inner)
    #expect(SidebarClickFocus.chevron(containing: inner) === hit)
    #expect(SidebarClickFocus.chevron(containing: row) == nil)
    var toggled = 0
    hit.toggle = { toggled += 1 }
    SidebarClickFocus.chevron(containing: inner)?.toggle()
    #expect(toggled == 1)
  }
}
