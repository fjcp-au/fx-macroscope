import Foundation
import MacsTestSupport
import MicroProtocol
import Testing

@testable import MacsModel

/// macs-5 step 2: `[macroscope] send-editor-context`, and the retired default migrated once.
@Suite struct EditorContextSettingTests {
  let scratch: ScratchDir
  let header = "format  = \"fx-macrospace-config\"\nversion = 2\n"

  init() throws { scratch = try ScratchDir() }

  private func defaults() throws -> UserDefaults {
    try #require(UserDefaults(suiteName: "EditorContextSettingTests-\(UUID())"))
  }

  private var userFile: URL { EditorContextSetting.userFile(userDirectory: scratch.url) }

  @Test func theContextGoesOnlyWhenOn() {
    #expect(EditorContextSetting.allowed(.viewer(path: "a.md"), on: false) == nil)
    #expect(EditorContextSetting.allowed(.viewer(path: "a.md"), on: true) != nil)
  }

  @Test func theKeyIsOffUnlessSet() throws {
    #expect(!MacroSpaceConfig().sendEditorContext)
    var config = MacroSpaceConfig()
    try config.apply(header + "[macroscope]\nsend-editor-context = true\n")
    #expect(config.sendEditorContext)
    try config.apply(header + "[macroscope]\nsend-editor-context = false\n")
    #expect(!config.sendEditorContext)
  }

  @Test func aValueThatIsNoBooleanIsAWarningAndOff() throws {
    var config = MacroSpaceConfig()
    try config.apply(header + "[macroscope]\nsend-editor-context = true\n")
    try config.apply(header + "[macroscope]\nsend-editor-context = \"yes\"\n")
    #expect(!config.sendEditorContext, "a narrower bad value turns it off")
    #expect(config.sendEditorContextProblem?.contains("`send-editor-context`") == true)
    try config.apply(header + "[macroscope]\nsend-editor-context = true\n")
    #expect(config.sendEditorContext)
    #expect(config.sendEditorContextProblem == nil)
  }

  @Test func anOnDefaultBecomesTheKeyInANewFile() throws {
    let defaults = try defaults()
    defaults.set(true, forKey: EditorContextSetting.legacyKey)
    #expect(try EditorContextSetting.migrateDefault(defaults, userDirectory: scratch.url))
    #expect(defaults.object(forKey: EditorContextSetting.legacyKey) == nil)
    var config = MacroSpaceConfig()
    try config.apply(try String(contentsOf: userFile, encoding: .utf8))
    #expect(config.sendEditorContext)
  }

  @Test func theKeyJoinsAnExistingSectionAndKeepsTheRest() throws {
    try (header + "# mine\n[macroscope]\ncolor = \"blue\"\n").write(
      to: userFile, atomically: true, encoding: .utf8)
    let defaults = try defaults()
    defaults.set(true, forKey: EditorContextSetting.legacyKey)
    try EditorContextSetting.migrateDefault(defaults, userDirectory: scratch.url)
    let text = try String(contentsOf: userFile, encoding: .utf8)
    #expect(text.contains("# mine"))
    #expect(text.contains("color = \"blue\""))
    #expect(text.contains("send-editor-context = true"))
  }

  @Test func aKeyAlreadySetIsLeftAlone() throws {
    let original = header + "[macroscope]\nsend-editor-context = false\n"
    try original.write(to: userFile, atomically: true, encoding: .utf8)
    let defaults = try defaults()
    defaults.set(true, forKey: EditorContextSetting.legacyKey)
    #expect(try !EditorContextSetting.migrateDefault(defaults, userDirectory: scratch.url))
    #expect(try String(contentsOf: userFile, encoding: .utf8) == original)
    #expect(defaults.object(forKey: EditorContextSetting.legacyKey) == nil)
  }

  @Test func anOffOrMissingDefaultWritesNothing() throws {
    let defaults = try defaults()
    #expect(try !EditorContextSetting.migrateDefault(defaults, userDirectory: scratch.url))
    defaults.set(false, forKey: EditorContextSetting.legacyKey)
    #expect(try !EditorContextSetting.migrateDefault(defaults, userDirectory: scratch.url))
    #expect(!FileManager.default.fileExists(atPath: userFile.path))
    #expect(defaults.object(forKey: EditorContextSetting.legacyKey) == nil)
  }
}
