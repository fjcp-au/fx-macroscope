import Testing

@testable import fx_macroscope

/// The log's line for an exit of fx-macroharness macs didn't ask for (macs-20): the exit
/// code, or killed, and its stderr's last lines.
struct HarnessExitLogTests {
  @Test func anExitCodeAndTheStderrTail() {
    #expect(
      WindowHarness.unexpectedExit(code: 101, stderrTail: ["thread 'main' panicked", "at src/x.rs"])
        == "fx-macroharness exited unexpectedly (exit code 101); stderr's last lines:\nthread 'main' panicked\nat src/x.rs")
  }

  @Test func killedWithNoStderr() {
    #expect(
      WindowHarness.unexpectedExit(code: nil, stderrTail: [])
        == "fx-macroharness exited unexpectedly (killed by a signal); no stderr")
  }
}
