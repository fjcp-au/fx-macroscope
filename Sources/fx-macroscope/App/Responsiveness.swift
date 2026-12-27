import Foundation
import MacsModel
import os

/// The app's signposts for what may make it feel slow (175721), seen in Instruments under the
/// subsystem `au.fjcp.fx-macroscope`, category `responsiveness`: a list pass, `refreshConversations`,
/// the routing of a harness batch, a terminal feed (in `MacsTerminal`), and a sidebar click.
enum Responsiveness {
  static let signposter = Signposts.responsiveness

  /// Runs `body` inside the interval `name`.
  @MainActor
  static func interval<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
    let state = signposter.beginInterval(name)
    defer { signposter.endInterval(name, state) }
    return try body()
  }

  /// An interval from now to the end of the main run loop's current turn, just before it waits:
  /// where Core Animation commits what the turn changed, so it is the click's next display commit.
  @MainActor
  static func intervalToNextCommit(_ name: StaticString) {
    let state = signposter.beginInterval(name)
    let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 0) { _, _ in
      signposter.endInterval(name, state)
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
  }
}
