import Foundation
import Observation
import Testing

@testable import MacsModel

/// 115939: the rows are found by an index, and a change the sidebar doesn't show wakes
/// nothing that reads the rows `untracked`.
@MainActor
struct MicroSpaceStoreIndexTests {
  let store = MicroSpaceStore()
  let roots = ["/tmp/ws-index-a", "/tmp/ws-index-b", "/tmp/ws-index-c"].map {
    URL(fileURLWithPath: $0)
  }

  /// `count` rows spread over the three microspaces, in turn.
  private func fill(_ count: Int) throws -> [Session] {
    let spaces = roots.map { store.openMicroSpace(at: $0) }
    return try (0..<count).map { index in
      try #require(store.addSession(to: spaces[index % spaces.count].id, selecting: false))
    }
  }

  private final class Fired: @unchecked Sendable { var count = 0 }

  /// How often `read` is woken by a change made in `change`.
  private func wakes(_ read: () -> Void, after change: () -> Void) -> Int {
    let fired = Fired()
    withObservationTracking(read, onChange: { fired.count += 1 })
    change()
    return fired.count
  }

  // MARK: The index

  @Test func rowsAreFoundByIDAndByMicrospace() throws {
    let rows = try fill(200)
    for row in rows { #expect(store.session(row.id) == row) }
    #expect(store.session(UUID()) == nil)
    for space in store.microspaces {
      let expected = rows.filter { $0.microspaceID == space.id }
      #expect(store.sessions(in: space.id) == expected, "in the store's order")
    }
  }

  @Test func theIndexFollowsRemovalsAndMoves() throws {
    let rows = try fill(30)
    store.removeSession(rows[4].id)
    #expect(store.session(rows[4].id) == nil)
    #expect(store.session(rows[5].id) == rows[5])
    let space = rows[0].microspaceID
    let before = store.sessions(in: space)
    store.moveSession(before[0].id, to: 3)
    let inOrder = store.sessions.filter { $0.microspaceID == space }.map(\.id)
    let found = store.sessions(in: space).map(\.id)
    #expect(found == inOrder)
    #expect(found != before.map(\.id))
    let gone = store.closeMicroSpace(space)
    #expect(gone.count == before.count)
    #expect(store.sessions(in: space).isEmpty)
    #expect(store.session(before[1].id) == nil)
  }

  @Test func aRowChangedInPlaceIsNotIndexedAgain() throws {
    let rows = try fill(10)
    let indexed = store.reindexCount
    store.renameSession(rows[2].id, to: "renamed")
    store.recordNotification(rows[3].id, body: "hello")
    #expect(store.reindexCount == indexed)
    _ = try fill(1)
    #expect(store.reindexCount > indexed, "a new row is")
  }

  // MARK: The sidebar's revision

  @Test func aChangeTheSidebarShowsRaisesTheRevision() throws {
    let rows = try fill(3)
    let revision = store.sidebarRevision
    store.renameSession(rows[0].id, to: "new name")
    #expect(store.sidebarRevision > revision)
  }

  @Test func aNotificationRaisesNoRevision() throws {
    let rows = try fill(3)
    let revision = store.sidebarRevision
    store.recordNotification(rows[0].id, body: "needs you")
    #expect(store.session(rows[0].id)?.lastNotification == "needs you")
    #expect(store.sidebarRevision == revision)
  }

  // MARK: Reading the rows untracked

  @Test func readingTheRowsTrackedIsWokenByAnyChange() throws {
    let rows = try fill(3)
    let id = rows[0].id
    let woken = wakes({ _ = store.session(id) }, after: {
      store.recordNotification(id, body: "x")
    })
    #expect(woken == 1)
  }

  @Test func readingTheRowsUntrackedIsNotWokenByAChangeTheSidebarDoesntShow() throws {
    let rows = try fill(3)
    let id = rows[0].id
    let woken = wakes(
      {
        _ = store.sidebarRevision
        store.untracked { _ = store.session(id); _ = store.sessions(in: rows[0].microspaceID) }
      },
      after: { store.recordNotification(id, body: "x") })
    #expect(woken == 0)
  }

  @Test func readingTheRowsUntrackedIsWokenByAChangeTheSidebarShows() throws {
    let rows = try fill(3)
    let id = rows[0].id
    let woken = wakes(
      {
        _ = store.sidebarRevision
        store.untracked { _ = store.session(id) }
      },
      after: { store.renameSession(id, to: "other") })
    #expect(woken == 1)
  }
}
