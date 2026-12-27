import AppKit
import Observation
import FXLog

private let log = FXLog.Logger(category: "folder-panel")

/// What marks an executable on disk as one file and not another: its inode, size and
/// modification time. An install that replaces the app bundle changes at least the inode.
struct BinaryIdentity: Equatable, Sendable {
  var inode: UInt64
  var size: Int64
  var modifiedSeconds: Int64
  var modifiedNanoseconds: Int64

  /// The identity of the file at `url`; nil when it can't be read (gone, or mid-replace).
  static func of(_ url: URL) -> BinaryIdentity? {
    var info = stat()
    guard stat(url.path, &info) == 0 else { return nil }
    return BinaryIdentity(
      inode: UInt64(info.st_ino), size: Int64(info.st_size),
      modifiedSeconds: Int64(info.st_mtimespec.tv_sec),
      modifiedNanoseconds: Int64(info.st_mtimespec.tv_nsec))
  }
}

/// Whether the app on disk is still the app that is running.
enum BinaryChange: Equatable {
  /// The file is the one the app launched from.
  case unchanged
  /// A different file is there now: the system's panel service, which checks the running
  /// app's code signature against the file, can no longer vouch for this process.
  case replaced
  /// Not decidable now: nothing was recorded at launch, or the file can't be read (an
  /// install in the middle of replacing it). Nothing is claimed; the next check decides.
  case unknown

  static func decide(launched: BinaryIdentity?, now: BinaryIdentity?) -> BinaryChange {
    guard let launched, let now else { return .unknown }
    return launched == now ? .unchanged : .replaced
  }
}

/// Watches for the app's own bundle being replaced while it runs (an install over it). From
/// then on the system's open-panel service refuses the running app (its code signature no
/// longer matches the file), so New Macrospace…, New Microspace… and Open… showed nothing,
/// and said nothing (20 Nov). The watch notices the replacement (`check`, at activation and
/// every half minute), so the window can say so (`UpdatedBanner`) and a picker can say to
/// quit and reopen (`FolderPanel`) instead of failing in silence. The app doesn't relaunch
/// itself (removed 27 Nov, backlog `20261123213850`): a helper outliving the app kept it in
/// the app's coalition, and macOS reported FXMacroscope as running background processes.
@MainActor
@Observable
final class AppUpdateWatch {
  static let shared = AppUpdateWatch()

  /// The executable the watch compares.
  let executable: URL?
  /// Its identity when the app launched.
  let launched: BinaryIdentity?
  /// Whether the file has been seen replaced. Once true it stays true: the running process
  /// is never the new binary.
  private(set) var isUpdated = false

  @ObservationIgnored private let identify: (URL) -> BinaryIdentity?
  @ObservationIgnored private var timer: Timer?

  init(
    executable: URL? = Bundle.main.executableURL,
    identify: @escaping (URL) -> BinaryIdentity? = BinaryIdentity.of
  ) {
    self.executable = executable
    self.identify = identify
    launched = executable.flatMap(identify)
  }

  /// Looks at the file now; whether it has been replaced.
  @discardableResult
  func check() -> Bool {
    if !isUpdated, let executable,
      BinaryChange.decide(launched: launched, now: identify(executable)) == .replaced
    {
      isUpdated = true
    }
    return isUpdated
  }

  /// Checks every half minute, for a window that stays in front through an install.
  func start() {
    guard timer == nil else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { _ = self?.check() }
    }
  }

  // MARK: The picker's alert

  /// The alert's words, for a picker that could not open: the update, or an unknown cause.
  static func pickerMessage(updated: Bool) -> (headline: String, detail: String) {
    if updated {
      return ("FXMacroscope has been updated", "Quit and reopen it to open folders.")
    }
    return ("The folder picker didn’t open", "Quitting and reopening FXMacroscope usually fixes it.")
  }

  /// Says why no picker came, and the way out: quit and reopen. OK only.
  func explainPicker() {
    let words = Self.pickerMessage(updated: isUpdated)
    let alert = NSAlert()
    alert.messageText = words.headline
    alert.informativeText = words.detail
    alert.addButton(withTitle: "OK")
    alert.runModal()
  }
}

/// How a folder picker is run: never failing in silence.
@MainActor
enum FolderPanel {
  /// How long a panel may take to appear before it counts as not coming.
  static let patience: TimeInterval = 2

  /// Whether a panel that has returned never really worked: it was given up on, or it
  /// returned something other than a choice without ever having been on screen.
  static func failed(
    response: NSApplication.ModalResponse, wasShown: Bool, abandoned: Bool
  ) -> Bool {
    abandoned || (response != .OK && !wasShown)
  }

  /// Whether a panel not yet seen on screen, `elapsed` seconds after it was asked for, is
  /// to be given up on.
  static func giveUp(wasShown: Bool, elapsed: TimeInterval) -> Bool {
    !wasShown && elapsed >= patience
  }

  /// What the run-loop timer watching a panel records.
  @MainActor
  private final class Sighting {
    var wasShown = false
    var abandoned = false
  }

  /// `panel.runModal()`, or nil when no panel was shown: the app's file has been replaced
  /// (the alert says to quit and reopen, and the panel is not called), or the panel did not
  /// appear within `patience` (it is closed, and the alert says the same).
  static func run(_ panel: NSOpenPanel, watch: AppUpdateWatch = .shared) -> NSApplication.ModalResponse? {
    if watch.check() {
      watch.explainPicker()
      return nil
    }
    let started = Date()
    let progress = Sighting()
    // The panel is shown when it is visible, key, or has said it became key: the remote
    // panel may not read as visible to the app's own window.
    let observer = NotificationCenter.default.addObserver(
      forName: NSWindow.didBecomeKeyNotification, object: panel, queue: .main
    ) { _ in MainActor.assumeIsolated { progress.wasShown = true } }
    let timer = Timer(timeInterval: 0.1, repeats: true) { _ in
      MainActor.assumeIsolated {
        if panel.isVisible || panel.isKeyWindow { progress.wasShown = true }
        guard !progress.abandoned,
          giveUp(wasShown: progress.wasShown, elapsed: Date().timeIntervalSince(started))
        else { return }
        progress.abandoned = true
        NSApp.abortModal()
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    let response = panel.runModal()
    timer.invalidate()
    NotificationCenter.default.removeObserver(observer)
    if failed(response: response, wasShown: progress.wasShown, abandoned: progress.abandoned) {
      log.error(
        "folder panel failed: wasShown \(progress.wasShown) abandoned \(progress.abandoned) response \(response.rawValue) elapsed \(Date().timeIntervalSince(started))"
      )
      panel.orderOut(nil)
      watch.explainPicker()
      return nil
    }
    return response
  }
}
