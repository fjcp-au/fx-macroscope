import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// `--check-data` (fx-agents-arch's `docs/fresh-install-design.md`): what saved data this
/// version can't read, reported and never touched.
struct DataCheckTests {
  let scratch: ScratchDir

  init() throws { scratch = try ScratchDir() }

  private var hosts: URL { scratch.url.appendingPathComponent("hosts.toml") }
  private var user: URL { scratch.url.appendingPathComponent("user", isDirectory: true) }

  private func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
  }

  private func check() -> [DataCheck.Finding] {
    DataCheck.findings(hostsFile: hosts, userDirectory: user)
  }

  @Test func noDataIsNothingToReport() {
    #expect(check().isEmpty)
    #expect(DataCheck.report([]) == "")
    #expect(DataCheck.exitStatus([]) == 0)
  }

  @Test func theFilesTheAppWritesAreCurrent() throws {
    try write(HostsFile.render([]), to: hosts)
    #expect(check().isEmpty)
  }

  @Test func aHostsFileItCantParseIsNamedWithWhy() throws {
    try write("[[hosts]]\nthis is not a field\n", to: hosts)
    let found = check()
    #expect(found.count == 1)
    #expect(found.first?.path == hosts.path)
    #expect(found.first?.reason.isEmpty == false)
    #expect(DataCheck.exitStatus(found) == 1)
  }

  @Test func aMacrospaceConfigFromAnotherVersionIsNamed() throws {
    let file = user.appendingPathComponent("macrospace.toml")
    try write("format = \"fx-macrospace-config\"\nversion = 1\n", to: file)
    let found = check()
    #expect(found.map(\.path) == [file.path])
  }

  @Test func eachFindingIsOneJSONLine() throws {
    let line = DataCheck.Finding(path: "/a \"b\"", reason: "bad\nline").jsonLine
    #expect(!line.contains("\n"))
    let object = try #require(
      JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String])
    #expect(object == ["path": "/a \"b\"", "reason": "bad\nline"])
    let report = DataCheck.report([
      DataCheck.Finding(path: "/x", reason: "r"), DataCheck.Finding(path: "/y", reason: "s"),
    ])
    #expect(report.split(separator: "\n").count == 2)
    #expect(report.hasSuffix("\n"))
  }

  @Test func theCheckChangesNothing() throws {
    let text = "[[hosts]]\nnot a field\n"
    try write(text, to: hosts)
    _ = check()
    #expect(try String(contentsOf: hosts, encoding: .utf8) == text)
  }
}
