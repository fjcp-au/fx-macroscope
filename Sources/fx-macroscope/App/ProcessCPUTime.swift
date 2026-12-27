import Darwin

/// CPU time of this process, for the sampling fixtures (`CPUFixture`, `CPUListFixture`).
enum ProcessCPUTime {
  /// The process's CPU time so far (user and system, every thread), in seconds.
  static func process() -> Double {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
    let time = { (t: timeval) in Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
    return time(usage.ru_utime) + time(usage.ru_stime)
  }

  /// The calling thread's CPU time so far, in seconds; call it on the main thread.
  static func mainThread() -> Double {
    var info = thread_basic_info()
    var count = mach_msg_type_number_t(
      MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
    let port = mach_thread_self()
    defer { mach_port_deallocate(mach_task_self_, port) }
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        thread_info(port, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return 0 }
    let time = { (t: time_value_t) in Double(t.seconds) + Double(t.microseconds) / 1e6 }
    return time(info.user_time) + time(info.system_time)
  }
}
