import Darwin
import FXLog
import AppKit
import Foundation

/// The app's memory, logged once a minute (115728, the analysis's rank 6), so growth shows in
/// `current.log` without Instruments: the footprint (what Activity Monitor's Memory column
/// shows), and the harness lines and main-queue hops so far, to set beside it.
@MainActor
final class MemoryLog {
  static let shared = MemoryLog()
  nonisolated static let log = FXLog.Logger(category: "memory")

  private var timer: Timer?
  private var lastFootprint: UInt64?
  /// A footprint rise past this in one minute logs what holds memory (094904).
  nonisolated static let jumpBytes: UInt64 = 1 << 30
  /// Slow view removals are logged past this many seconds.
  nonisolated static let slowRemoval: Double = 0.2
  /// Views removed this minute, by class (the deck's detach, a host's take).
  private var removals: [String: Int] = [:]
  /// The last pane changes, newest last.
  private var changes: [String] = []

  /// Whether the footprint rose over `jumpBytes` since the last minute.
  nonisolated static func jumped(from before: UInt64?, to now: UInt64?) -> Bool {
    guard let before, let now, now > before else { return false }
    return now - before > jumpBytes
  }

  /// Notes a view taken out of a window, and logs it when it took over `slowRemoval`.
  func noteRemoval(_ view: NSView, seconds: Double, why: String) {
    let name = String(describing: type(of: view))
    removals[name, default: 0] += 1
    note("\(why) \(name)")
    if seconds > Self.slowRemoval {
      Self.log.warning("slow removal: \(name), \(view.subviews.count) subviews, \(Int(seconds * 1000)) ms")
    }
  }

  /// Adds a pane change to the ring of the last three.
  func note(_ what: String) {
    changes.append("\(what) at \(Date().formatted(date: .omitted, time: .standard))")
    if changes.count > 3 { changes.removeFirst() }
  }

  /// Times `view.removeFromSuperview()` and notes it.
  func remove(_ view: NSView, why: String) {
    let start = ContinuousClock.now
    view.removeFromSuperview()
    let spent = ContinuousClock.now - start
    noteRemoval(view, seconds: Double(spent.components.seconds) + Double(spent.components.attoseconds) / 1e18, why: why)
  }

  /// Per window: its views, constraints and the panes a deck holds.
  private func holders() -> String {
    func walk(_ view: NSView, _ views: inout Int, _ constraints: inout Int, _ decks: inout [String]) {
      views += 1
      constraints += view.constraints.count
      if let deck = view as? PaneDeck { decks.append("\(deck.subviews.count) of \(deck.paneCount)") }
      for sub in view.subviews { walk(sub, &views, &constraints, &decks) }
    }
    var parts: [String] = []
    for window in NSApp.windows {
      guard let root = window.contentView?.superview else { continue }
      var (views, constraints, decks) = (0, 0, [String]())
      walk(root, &views, &constraints, &decks)
      parts.append("window \(window.windowNumber): \(views) views, \(constraints) constraints, deck panes attached of all \(decks)")
    }
    return parts.joined(separator: "; ")
  }

  /// One line each minute; past a jump, also the holders.
  private func tick() {
    let now = Self.footprint()
    Self.log.info(Self.line(footprint: now))
    if Self.jumped(from: lastFootprint, to: now) {
      Self.log.warning(
        "footprint jumped over \(Self.jumpBytes >> 30) GB in a minute; \(holders()); removals \(removals); last pane changes \(changes)")
    }
    // Beside it, only in a minute with a hang (175721).
    if let hangs = MainThreadWatchdog.shared.takeLine() { Self.log.info(hangs) }
    lastFootprint = now
    removals = [:]
    logCPU()
    for line in extraLines() { Self.log.info(line) }
  }

  /// More lines for the minute, from the models (the `sidebar bumps` line, 213029); set by the app.
  var extraLines: @MainActor () -> [String] = { [] }

  /// The main thread's Mach port, taken at launch, and the CPU seconds read at the last line.
  private var mainThread: mach_port_t = 0
  private var lastMain: Double = 0
  private var lastProcess: Double = 0
  private var lastRead = SuspendingClock.now
  private var minutes = 0

  /// Starts the minute's line; the app calls it once, at launch.
  func start() {
    guard timer == nil else { return }
    mainThread = mach_thread_self()
    lastMain = Self.threadSeconds(mainThread)
    lastProcess = Self.processSeconds()
    lastRead = SuspendingClock.now
    lastFootprint = Self.footprint()
    Self.log.info(Self.line(footprint: lastFootprint))
    timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
      MainActor.assumeIsolated { MemoryLog.shared.tick() }
    }
  }

  /// `main thread cpu: 34% of the minute; process cpu 61%` (213029): every minute while the main
  /// thread is over 20%, and every 10th minute otherwise. Counts in the background too.
  private func logCPU() {
    minutes += 1
    let main = Self.threadSeconds(mainThread)
    let process = Self.processSeconds()
    let now = SuspendingClock.now
    let elapsed = max(0.001, Double((now - lastRead).components.seconds) + Double((now - lastRead).components.attoseconds) / 1e18)
    lastRead = now
    let (mainShare, processShare) = ((main - lastMain) / elapsed * 100, (process - lastProcess) / elapsed * 100)
    (lastMain, lastProcess) = (main, process)
    guard mainShare > 20 || minutes % 10 == 0 else { return }
    Self.log.info(String(format: "main thread cpu: %.0f%% of the minute; process cpu %.0f%% of a core", mainShare, processShare))
  }

  /// A thread's user plus system CPU seconds.
  nonisolated static func threadSeconds(_ thread: mach_port_t) -> Double {
    var info = thread_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return 0 }
    func seconds(_ t: time_value_t) -> Double { Double(t.seconds) + Double(t.microseconds) / 1e6 }
    return seconds(info.user_time) + seconds(info.system_time)
  }

  /// The process's user plus system CPU seconds.
  nonisolated static func processSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
    return seconds(usage.ru_utime) + seconds(usage.ru_stime)
  }

  /// The process's footprint in bytes (`phys_footprint`), or nil when the kernel won't say.
  nonisolated static func footprint() -> UInt64? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : nil
  }

  /// One log line: `footprint 412.3 MB; harness lines 120345, main hops 812`.
  nonisolated static func line(
    footprint: UInt64? = footprint(), traffic: HarnessTraffic = .all
  ) -> String {
    let size = footprint.map { String(format: "%.1f MB", Double($0) / 1_048_576) } ?? "unknown"
    return "footprint \(size); harness lines \(traffic.events), main hops \(traffic.hops)"
  }
}
