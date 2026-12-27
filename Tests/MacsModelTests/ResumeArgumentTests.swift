import Foundation
import Testing

@testable import MacsModel

/// A saved conversation name resumes by its stamp, so a rename (which appends `-slug` to the
/// directory name) doesn't leave the saved name pointing at nothing.
struct ResumeArgumentTests {
  let oldName = "2026-11-04-220652+1100-oldslug"
  let stamp = "2026-11-04-220652+1100"

  @Test func aSavedFullNameResumesByItsStamp() {
    #expect(LaunchCommand.resumeArgument(oldName) == stamp)
    #expect(LaunchCommand.resumeArgument(stamp) == stamp)
    #expect(LaunchCommand.resumeArgument(oldName + "-renamed-again") == stamp)
  }

  @Test func aNewConversationAndAnyOtherNamePassThrough() {
    #expect(LaunchCommand.resumeArgument(nil) == LaunchCommand.newConversation)
    #expect(LaunchCommand.resumeArgument("-") == "-")
    #expect(LaunchCommand.resumeArgument("dev") == "dev")
    #expect(LaunchCommand.resumeArgument("2026-11-04-22065x+1100-a") == "2026-11-04-22065x+1100-a")
  }

  @Test func aLocalAgentOpensTheAgentSavedBeforeARename() {
    let ms = MicroSpace(url: URL(fileURLWithPath: "/tmp/ws"))
    let command = LaunchCommand.session(
      .microAgent, in: ms, resume: .init(conversation: oldName), inheriting: ["HOME": "/h"])
    #expect(command.arguments.last == stamp)
  }

  @Test func aRemoteAgentOpensTheAgentSavedBeforeARename() {
    let host = SSHHost(name: "laptop", destination: "user@laptop.local")
    let ms = MicroSpace(host: host, path: "/srv/x")
    let command = LaunchCommand.session(
      .microAgent, in: ms, resume: .init(conversation: oldName), inheriting: ["HOME": "/h"])
    #expect(command.arguments.last?.hasSuffix("sh '\(stamp)'") == true)
    #expect(command.arguments.last?.contains("oldslug") == false)
  }
}
