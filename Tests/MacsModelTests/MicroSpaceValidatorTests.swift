import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

struct MicroSpaceValidatorTests {
  let scratch: ScratchDir

  init() throws { scratch = try ScratchDir() }

  private func resolved(_ url: URL) -> URL {
    url.standardizedFileURL.resolvingSymlinksInPath()
  }

  @Test func acceptsDirectoryWithMarkerFolder() throws {
    let ws = try scratch.dir("good")
    try scratch.dir("good/.microspace")
    #expect(MicroSpaceValidator.validate(ws) == .success(resolved(ws)))
  }

  @Test func rejectsTheRetiredMarkerName() throws {
    let ws = try scratch.dir("legacy")
    try scratch.dir("legacy/.fx-micro-agent")
    #expect(MicroSpaceValidator.validate(ws) == .failure(.missingMarker(resolved(ws))))
  }

  @Test func acceptsASymlinkToAMicroSpaceAndReturnsTheRealPath() throws {
    let ws = try scratch.dir("real")
    try scratch.dir("real/.microspace")
    let link = scratch.url.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: ws)
    #expect(MicroSpaceValidator.validate(link) == .success(resolved(ws)))
  }

  @Test func rejectsMissingPath() {
    let missing = scratch.url.appendingPathComponent("nope")
    let result = MicroSpaceValidator.validate(missing)
    #expect(result == .failure(.doesNotExist(resolved(missing))))
  }

  @Test func rejectsAFile() throws {
    let f = try scratch.file("plain.txt")
    #expect(MicroSpaceValidator.validate(f) == .failure(.notADirectory(resolved(f))))
  }

  @Test func rejectsDirectoryWithoutMarker() throws {
    let d = try scratch.dir("bare")
    #expect(MicroSpaceValidator.validate(d) == .failure(.missingMarker(resolved(d))))
  }

  @Test func rejectsMarkerThatIsAFile() throws {
    let d = try scratch.dir("odd")
    try scratch.file("odd/.microspace")
    #expect(MicroSpaceValidator.validate(d) == .failure(.markerNotADirectory(resolved(d), ".microspace")))
  }

  @Test func errorMessagesExplainTheProblem() {
    let u = URL(fileURLWithPath: "/x/proj")
    let cases: [(MicroSpaceValidationError, String)] = [
      (.doesNotExist(u), "doesn't exist"),
      (.notADirectory(u), "is a file, not a folder"),
      (.missingMarker(u), "has no .microspace/ folder"),
      (.markerNotADirectory(u, ".microspace"), "it's a file rather than a folder"),
    ]
    for (error, phrase) in cases {
      #expect(error.errorDescription?.contains(phrase) == true)
    }
    #expect(MicroSpaceValidationError.missingMarker(u).recoverySuggestion != nil)
    #expect(MicroSpaceValidationError.notADirectory(u).recoverySuggestion == nil)
  }
}
