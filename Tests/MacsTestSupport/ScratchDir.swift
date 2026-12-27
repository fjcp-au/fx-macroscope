import Foundation

/// Throwaway directory under the process temp dir (`$/tmp/` when run inside MICA).
package final class ScratchDir {
  package let url: URL

  package init() throws {
    url = FileManager.default.temporaryDirectory
      .appendingPathComponent("fx-macroscope-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  deinit { try? FileManager.default.removeItem(at: url) }

  @discardableResult
  package func dir(_ path: String) throws -> URL {
    let u = url.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
  }

  @discardableResult
  package func file(_ path: String) throws -> URL {
    let u = url.appendingPathComponent(path)
    try Data().write(to: u)
    return u
  }
}
