import Foundation
import Testing

import MacsModel
@testable import MacsTerminal

struct LaunchCommandTests {
  let dir = URL(fileURLWithPath: "/tmp/ws")

  @Test func microAgentRunsThroughALoginShellInTheMicroSpace() {
    let cmd = LaunchCommand.microAgent(in: dir, inheriting: [:])
    #expect(cmd.executable == "/bin/zsh")
    #expect(cmd.arguments == ["-l", "-i", "-c", #"exec fx-microharness "$1""#, "zsh", "-"])
    #expect(cmd.currentDirectory == dir)
  }

  @Test func microAgentCarriesNoCwdHook() {
    let micro = LaunchCommand.microAgent(in: dir, inheriting: ["HOME": "/Users/x"])
    #expect(micro.environment["ZDOTDIR"] == nil, "MICA panes don't report a directory")
  }

  @Test func aSavedConversationResumesInsteadOfStartingFresh() {
    let local = LaunchCommand.microAgent(in: dir, conversation: "dev-docs", inheriting: [:])
    #expect(local.arguments.last == "dev-docs")
    let remote = LaunchCommand.remote(
      .microAgent, on: SSHHost(name: "laptop", destination: "user@laptop.local"),
      in: "~/proj", conversation: "141229", inheriting: [:])
    #expect(remote.arguments.last!.contains("141229"))
  }

  @Test func conversationIsAnArgumentNeverScriptText() {
    let hostile = "x; touch /tmp/pwned $(id)"
    let cmd = LaunchCommand.microAgent(in: dir, conversation: hostile, inheriting: [:])
    #expect(cmd.arguments[3] == #"exec fx-microharness "$1""#)
    #expect(cmd.arguments.last == hostile)
  }

  @Test func environmentIsMinimalButKeepsIdentityPathAgentAndLocale() {
    let parent = [
      "HOME": "/Users/x", "USER": "f", "LOGNAME": "f", "PATH": "/bin", "SHELL": "/bin/zsh",
      "TMPDIR": "/t", "SECRET_TOKEN": "x", "TERM": "dumb", "SSH_AUTH_SOCK": "/agent",
      "LANG": "en_AU.UTF-8", "LC_TIME": "en_GB.UTF-8",
    ]
    let env = LaunchCommand.terminalEnvironment(inheriting: parent, fallbackLocale: "C.UTF-8")
    #expect(env["TERM"] == "xterm-256color")
    #expect(env["COLORTERM"] == "truecolor")
    #expect(env["LANG"] == "en_AU.UTF-8")
    #expect(env["LC_TIME"] == "en_GB.UTF-8")
    #expect(env["SSH_AUTH_SOCK"] == "/agent")
    #expect(env["HOME"] == "/Users/x")
    #expect(env["PATH"] == "/bin")
    #expect(env["TMPDIR"] == "/t")
    #expect(env["SECRET_TOKEN"] == nil)
  }

  @Test func langFallsBackToTheSystemLocale() {
    let env = LaunchCommand.terminalEnvironment(inheriting: [:], fallbackLocale: "en_AU.UTF-8")
    #expect(env["LANG"] == "en_AU.UTF-8")
    #expect(env["SSH_AUTH_SOCK"] == nil)
  }

  @Test(arguments: [
    ("en_AU", true, "en_AU.UTF-8"),
    ("en_AU@rg=gbzzzz", true, "en_AU.UTF-8"),
    ("en_AU", false, "en_US.UTF-8"),
    ("en", true, "en_US.UTF-8"),
    ("zh-Hans_CN", true, "en_US.UTF-8"),
  ])
  func systemLocale(identifier: String, exists: Bool, expected: String) {
    #expect(LaunchCommand.systemLocale(identifier: identifier, exists: { _ in exists }) == expected)
  }

  @Test func systemLocaleDefaultsAreUsable() {
    #expect(LaunchCommand.systemLocale().hasSuffix(".UTF-8"))
  }

  @Test func environmentListIsSortedKeyValuePairs() {
    let cmd = LaunchCommand(
      executable: "/bin/sh", arguments: [], environment: ["B": "2", "A": "1"],
      currentDirectory: dir)
    #expect(cmd.environmentList == ["A=1", "B=2"])
  }

  @Test func defaultEnvironmentComesFromThisProcess() {
    let cmd = LaunchCommand.microAgent(in: dir)
    #expect(cmd.environment["HOME"] == ProcessInfo.processInfo.environment["HOME"])
  }
}

struct ActivityThrottleTests {
  @Test func emitsAtMostOncePerInterval() {
    let throttle = ActivityThrottle(interval: 1)
    let t0 = Date(timeIntervalSince1970: 100)
    #expect(throttle.shouldEmit(at: t0))
    #expect(!throttle.shouldEmit(at: t0.addingTimeInterval(0.5)))
    #expect(throttle.shouldEmit(at: t0.addingTimeInterval(1)))
    #expect(!throttle.shouldEmit(at: t0.addingTimeInterval(1.9)))
  }

  @Test func defaultsToNow() {
    let throttle = ActivityThrottle(interval: 60)
    #expect(throttle.shouldEmit())
    #expect(!throttle.shouldEmit())
  }
}
