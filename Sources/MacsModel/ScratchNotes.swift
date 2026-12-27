import Foundation

/// Scratch notes (macs-6; fx-agents-arch item `20261124132912`, design
/// `132912-scratch-note-design.md`; fx-macroharness 1.145.0's `scratch-note-new`): empty
/// markdown files the harness makes in the shared scratch microspace's `notes/` folder,
/// each named by the time it was made (`2026-11-27-104512+0800.md`, a second in one second
/// `…-2.md`). The scratch window lists them under a Notes row, newest first, each titled by
/// its first line, else by its time while it is empty.
package enum ScratchNotes {
  /// The folder, in the shared scratch microspace.
  package static let folderName = "notes"
  /// The longest title a note's first line gives; longer is cut, with an ellipsis.
  package static let titleLimit = 60
  /// How much of a note is read for its title: its first non-blank line is in it.
  package static let titleReadLimit = 4096

  /// The notes folder of the scratch macrospace `scratch`: `scratch/scratch/notes/`.
  package static func folder(in scratch: URL) -> URL {
    URL(fileURLWithPath: ScratchSpace.standard(scratch), isDirectory: true)
      .appending(path: ScratchSpace.sharedName, directoryHint: .isDirectory)
      .appending(path: folderName, directoryHint: .isDirectory)
  }

  /// A folder relative to the shared scratch microspace (a `WorkdirTree` key) is the notes
  /// folder: the notes are its files; a folder inside it is an ordinary one.
  package static func isNotesFolder(_ folder: String?) -> Bool { folder == folderName }

  /// A note's title from its text: the first line that isn't blank, a markdown heading's
  /// `#`s and the spaces after them stripped (a heading's only: `#tag` keeps its `#`), cut to `titleLimit` characters (an ellipsis
  /// after); nil when the text is blank (the row shows the note's time).
  package static func title(firstLineOf text: some StringProtocol) -> String? {
    for line in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
      var trimmed = Substring(line).trimmingCharacters(in: .whitespaces)[...]
      let hashes = trimmed.prefix { $0 == "#" }
      let after = trimmed.dropFirst(hashes.count)
      if !hashes.isEmpty, after.first.map({ $0 == " " || $0 == "\t" }) ?? true {
        trimmed = after.drop { $0 == " " || $0 == "\t" }
      }
      let title = trimmed.trimmingCharacters(in: .whitespaces)
      guard !title.isEmpty else { continue }
      guard title.count > titleLimit else { return title }
      return String(title.prefix(titleLimit)).trimmingCharacters(in: .whitespaces) + "…"
    }
    return nil
  }

  /// The time a note's name says (`2026-11-27-104512+0800.md`, `…-2.md`); nil for a name of
  /// any other shape (a renamed note: its file's creation date stands in).
  package static func date(ofName name: String) -> Date? {
    var base = Substring(name)
    if base.hasSuffix(".md") { base = base.dropLast(3) }
    guard base.count >= 22 else { return nil }
    let rest = base.dropFirst(22)
    if !rest.isEmpty {
      guard rest.first == "-", rest.count > 1, rest.dropFirst().allSatisfy(\.isASCII),
        rest.dropFirst().allSatisfy(\.isNumber)
      else { return nil }
    }
    return ScratchSpace.date(ofStamp: base.prefix(22))
  }

  /// An empty note's title: its time, `27 Nov 10:45`, in `timeZone`.
  package static func timeTitle(_ date: Date, timeZone: TimeZone = .current) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "d MMM HH:mm"
    return formatter.string(from: date)
  }

  /// A note as the Notes row lists it: its file's name, and when it was made (its name's
  /// stamp, else its file's creation date; nil when neither is known).
  package struct Listed: Equatable, Sendable {
    package let name: String
    package let made: Date?

    package init(name: String, created: Date?) {
      self.name = name
      made = ScratchNotes.date(ofName: name) ?? created
    }
  }

  /// Newest first: by when each was made, one with no date last; a tie by name, the
  /// later (`…-2` after its first) first.
  package static func ordered(_ notes: [Listed]) -> [Listed] {
    notes.sorted { a, b in
      switch (a.made, b.made) {
      case (let x?, let y?) where x != y: return x > y
      case (.some, nil): return true
      case (nil, .some): return false
      // Without the `.md`: `.` sorts after `-`, which would put a first before its `-2`.
      default:
        let x = (a.name as NSString).deletingPathExtension
        let y = (b.name as NSString).deletingPathExtension
        return x.localizedStandardCompare(y) == .orderedDescending
      }
    }
  }

  /// The first `titleReadLimit` bytes of the file at `url`, as text (nil when unreadable).
  package static func head(of url: URL) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: titleReadLimit) else { return "" }
    // A cut in the middle of a character loses only that character.
    return String(decoding: data, as: UTF8.self)
  }
}
