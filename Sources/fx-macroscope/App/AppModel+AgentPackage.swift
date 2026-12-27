import Foundation
import MacsModel

extension AppModel {
  /// Selects the agent of the package at `path` in the microspace `id` (a `.agent` opened
  /// from the Finder), starting nothing. Until the window's harness has listed the
  /// microspace's package agents, the open waits for that listing (`openPendingPackage`).
  func openPackage(_ path: URL, in id: MicroSpace.ID) {
    // The human opened this package: it is his choice, and it drops the record a restore still
    // holds (macs-3, 153924). This runs before `settleHeldRecords` (the listing's), so the
    // held selection is not put back over it when the listing lands.
    dropHeldRecord(of: macroWindow)
    if let row = packageRow(path, in: id) {
      pendingPackage = nil
      select(row.id)
      return
    }
    pendingPackage = (id, path)
    // A harness that offers no packages lists none: say so now, not never.
    if let harness = windowHarness, !harness.offersPackages { openPendingPackage(in: id) }
  }

  /// The open `openPackage` kept, once the microspace `id`'s package agents are listed:
  /// its row selected, or an alert when the listing has no such agent.
  func openPendingPackage(in id: MicroSpace.ID) {
    guard let pending = pendingPackage, pending.microspace == id else { return }
    pendingPackage = nil
    if let row = packageRow(pending.path, in: id) {
      select(row.id)
    } else {
      alert = AppAlert(
        title: "No such agent",
        message: "“\(pending.path.lastPathComponent)” isn't an agent FXMacroscope can list here.")
    }
  }

  /// Whether microspace `id`'s agents are still to be listed by the window's harness: it
  /// has a location there, and no listing of it has landed. False with no harness, for a
  /// microspace outside it (no listing comes), once a hello offers no packages (the old
  /// store is read from disk), and once the listing or the link failed (091747).
  func awaitsAgentListing(_ id: MicroSpace.ID) -> Bool {
    guard let harness = windowHarness, !(harness.hasSaidHello && !harness.offersPackages),
      !listingFailed(id), let url = store.microspace(id)?.url, harness.location(of: url) != nil
    else { return false }
    return packageListingApplied[id] == nil
  }

  /// Whether microspace `id`'s agents went unlisted: its listing failed before any landed, or
  /// the window's harness link did (091747).
  func listingFailed(_ id: MicroSpace.ID) -> Bool {
    failedListings.contains(id) || harnessLink.failed
  }

  /// The opens `openPath` kept (085515), each once its own microspace's agents are listed, or
  /// its listing failed: run then, in order, in the window each came to, after any held record
  /// has been put back. The others keep waiting (091747).
  func openPendingPath() {
    let ready = pendingOpens.filter { !awaitsAgentListing($0.microspace) }
    guard !ready.isEmpty else { return }
    pendingOpens.removeAll { !awaitsAgentListing($0.microspace) }
    for open in ready {
      within(open.window) { openPath(open.path, conversation: open.conversation) }
    }
  }

  /// Starts the window's harness for the listing an open waits on: a macrospace's mover
  /// starts it anyway, but nothing starts the "(no macrospace)" window's (091747). One that
  /// can't start settles the waiting opens.
  func startHarnessForListing() {
    guard let harness = windowHarness else { return }
    do {
      try harness.start()
    } catch {
      windowLog.error("the harness didn't start for an open's listing: \(error)")
      failedListings.formUnion(pendingOpens.map(\.microspace))
      openPendingPath()
    }
  }

  private func packageRow(_ path: URL, in id: MicroSpace.ID) -> Session? {
    guard let root = store.microspace(id)?.url else { return nil }
    return AgentPackageOpen.row(for: path, root: root, in: store.sessions(in: id))
  }
}

/// An `openPath` waiting for its microspace's agents to be listed (`AppModel.pendingOpens`).
struct PendingOpen {
  weak var window: MacroWindow?
  let microspace: MicroSpace.ID
  let path: URL
  let conversation: String?
}
