import Foundation

/// The Settings window's file panes (arch's settings design, macs-a): which config files
/// each pane lists, in order, with one small line on how far each reaches (003724):
/// macrospace files before microspace files, each shared file before its `.local`.
///
/// - The file names live here alone: miha's planned rename of the user files
///   (`microspace.toml` to `defaults.toml`) is then a change to this table.
/// - Open on a missing file makes it with its kind's header (`make`).
/// - A bad file is not checked here: the macrospace's open alert and
///   `fx-microharness --check` report it.
package enum SettingsFiles {
  /// The settings window's panes, in order.
  package enum Pane: String, CaseIterable, Sendable {
    case user, macrospace, microspace, agent

    /// Its tab's label, and the window's title while it is chosen.
    package var title: String {
      switch self {
      case .user: "User"
      case .macrospace: "Macrospace"
      case .microspace: "Microspace"
      case .agent: "Agent"
      }
    }

    /// When a change to its files applies; nil for the Agent pane, which lists none.
    package var footer: String? {
      switch self {
      case .user, .macrospace:
        "FXMacroscope reads these as a window opens: close and reopen the macrospace. "
          + "Agents read the microspace files as they start: restart them."
      case .microspace: "Agents read these as they start: restart an agent to apply a change."
      case .agent: nil
      }
    }
  }

  /// Which program reads a file, and so the header a new one gets.
  package enum Kind: Sendable {
    /// FXMacroscope and the macro harness.
    case macrospace
    /// MICA, the micro harness.
    case microspace

    /// A new file's text: its format and version.
    package var header: String {
      switch self {
      case .macrospace: Self.text(format: MacroSpaceConfig.format, version: MacroSpaceConfig.version)
      case .microspace:
        Self.text(format: SettingsFiles.microspaceFormat, version: SettingsFiles.microspaceVersion)
      }
    }

    private static func text(format: String, version: Int) -> String {
      """
      format  = "\(format)"
      version = \(version)

      """
    }
  }

  /// The micro harness's config format and version, as its files start.
  package static let microspaceFormat = "fx-microspace-config"
  package static let microspaceVersion = 2

  /// How far a file's settings reach.
  package enum Reach: String, Sendable {
    case committed = "committed"
    case thisMac = "this Mac only"
    case everyMacrospace = "every macrospace on this Mac"
    case everyMacrospaceNotShared = "every macrospace on this Mac, not shared"
    case everyMicrospace = "every microspace on this Mac"
    case everyMicrospaceNotShared = "every microspace on this Mac, not shared"
  }

  /// One row of a pane.
  package struct File: Equatable, Sendable {
    /// Where it is.
    package var url: URL
    /// As the row names it: the path from the pane's folder.
    package var name: String
    /// A line after its reach: the shipped defaults' notice.
    package var note: String?
    package var reach: Reach
    package var kind: Kind
    /// The shipped defaults: Show in Finder only, never Open (each release overwrites them).
    package var shipped = false
  }

  /// The shipped defaults' line.
  package static let shippedNote = "Shipped defaults: each release overwrites them"

  /// The User pane's files, all in the user's config folder (`~/.config/fx-agents/`).
  package static func user(directory: URL) -> [File] {
    func file(_ name: String, _ reach: Reach, _ kind: Kind) -> File {
      File(url: directory.appendingPathComponent(name), name: name, reach: reach, kind: kind)
    }
    var shipped = file("microspace.toml", .everyMicrospace, .microspace)
    shipped.note = shippedNote
    shipped.shipped = true
    return [
      file("macrospace.toml", .everyMacrospace, .macrospace),
      file("macrospace.local.toml", .everyMacrospaceNotShared, .macrospace),
      shipped,
      file("microspace.local.toml", .everyMicrospaceNotShared, .microspace),
    ]
  }

  /// The Macrospace pane's files: its own config, then the defaults for its microspaces.
  package static func macrospace(root: URL) -> [File] {
    let marker = MacroSpaceFolder.markerName
    func file(_ name: String, _ reach: Reach, _ kind: Kind) -> File {
      File(
        url: root.appendingPathComponent(marker).appendingPathComponent(name),
        name: marker + "/" + name, reach: reach, kind: kind)
    }
    return [
      file("config.toml", .committed, .macrospace),
      file("config.local.toml", .thisMac, .macrospace),
      file("microspace.toml", .committed, .microspace),
      file("microspace.local.toml", .thisMac, .microspace),
    ]
  }

  /// The Microspace pane's files.
  package static func microspace(root: URL) -> [File] {
    let marker = MicroSpaceValidator.markerNames[0]
    func file(_ name: String, _ reach: Reach) -> File {
      File(
        url: root.appendingPathComponent(marker).appendingPathComponent(name),
        name: marker + "/" + name, reach: reach, kind: .microspace)
    }
    return [file("config.toml", .committed), file("config.local.toml", .thisMac)]
  }

  /// Makes `file` with its kind's header, and its folder with it, unless it is there
  /// already (then it is left as it is). True when it made it.
  @discardableResult
  package static func make(_ file: File, fileManager: FileManager = .default) throws -> Bool {
    guard !fileManager.fileExists(atPath: file.url.path) else { return false }
    try fileManager.createDirectory(
      at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(file.kind.header.utf8).write(to: file.url, options: .withoutOverwriting)
    return true
  }
}
