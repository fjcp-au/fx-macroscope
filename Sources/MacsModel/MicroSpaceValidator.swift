import Foundation

/// Why a directory can't be opened as a microspace. Messages are written for the user.
package enum MicroSpaceValidationError: Error, Equatable, LocalizedError {
  case doesNotExist(URL)
  case notADirectory(URL)
  case missingMarker(URL)
  case markerNotADirectory(URL, String)

  package var errorDescription: String? {
    switch self {
    case .doesNotExist(let url):
      "“\(url.path)” doesn't exist."
    case .notADirectory(let url):
      "“\(url.lastPathComponent)” is a file, not a folder."
    case .missingMarker(let url):
      "“\(url.lastPathComponent)” isn't an fx-microharness microspace: it has no "
        + "\(MicroSpaceValidator.markerList) folder."
    case .markerNotADirectory(let url, let name):
      "“\(url.lastPathComponent)” has a \(name) entry, but it's a file rather than a folder."
    }
  }

  package var recoverySuggestion: String? {
    switch self {
    case .missingMarker:
      "Choose the folder that contains \(MicroSpaceValidator.markerList), "
        + "or run fx-microharness there once to create it."
    default: nil
    }
  }
}

/// A microspace is any directory carrying the marker folder, the same rule MICA
/// applies.
package enum MicroSpaceValidator {
  /// The marker folder name.
  package static let markerNames = [".microspace"]

  /// The name as a user-facing list: ".microspace/".
  package static var markerList: String {
    markerNames.map { "\($0)/" }.joined(separator: " or ")
  }

  package static func validate(
    _ url: URL, fileManager: FileManager = .default
  ) -> Result<URL, MicroSpaceValidationError> {
    let dir = url.standardizedFileURL.resolvingSymlinksInPath()
    switch kind(of: dir, fileManager) {
    case .missing: return .failure(.doesNotExist(dir))
    case .file: return .failure(.notADirectory(dir))
    case .directory: break
    }
    for name in markerNames {
      switch kind(of: dir.appendingPathComponent(name), fileManager) {
      case .missing: continue
      case .file: return .failure(.markerNotADirectory(dir, name))
      case .directory: return .success(dir)
      }
    }
    return .failure(.missingMarker(dir))
  }

  private enum Kind { case missing, file, directory }

  private static func kind(of url: URL, _ fileManager: FileManager) -> Kind {
    var isDir: ObjCBool = false
    guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir) else { return .missing }
    return isDir.boolValue ? .directory : .file
  }
}
