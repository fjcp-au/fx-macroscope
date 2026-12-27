import AppKit
import MacsEditor
import MacsModel
import MacsTerminal
import MicroProtocol

/// The preview mode (122002): the debug build started with `-PreviewScreen NAME` shows one
/// window holding the named screen, fed by made-up data, so a big UI rework's first piece
/// can be shown to the human on his Mac with no install.
///
/// - It runs only as the debug build (`DevBuild`), the same bundle as the sampling fixture:
///   no `WindowManager`, no macrospace, no harness, no agent, nothing of the app's config,
///   state or cache. The installed app never previews.
/// - The name comes from the launch arguments alone, never the saved defaults.
/// - Closing the window quits it.
/// - A rework's first piece adds its screen to `PreviewScreens`, with its demo data.
struct PreviewMode: Equatable, Sendable {
  static let key = "PreviewScreen"

  var screen: String

  /// The preview this launch's arguments ask for, or nil: the debug build then refuses to
  /// start, as it always did.
  static var launch: PreviewMode? {
    PreviewMode(arguments: UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain))
  }

  init?(arguments: [String: Any]) {
    guard let name = arguments[Self.key] as? String, !name.isEmpty else { return nil }
    screen = name
  }
}

/// The screens a preview can show, by name.
@MainActor
enum PreviewScreens {
  /// A screen: the view for the window, made fresh each time.
  typealias Maker = @MainActor () -> NSView

  /// In the order they are listed to someone who named none that exists.
  static let catalogue: [(name: String, make: Maker)] = [
    ("transcript", transcript)
  ]

  static var names: [String] { catalogue.map(\.name) }

  static func make(_ name: String) -> NSView? {
    catalogue.first { $0.name == name }?.make()
  }

  /// The conversation pane with made-up rows: the catalogue's first entry, and what a new
  /// screen's entry copies.
  private static func transcript() -> NSView {
    let pane = PaneFactory.transcriptPane()
    pane.agentChannel = { PreviewChannel() }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    var index = 0
    while pane.transcript.entries.count < 40, index < 160 {
      for message in CPUFixture.messages(at: index) { pane.receive(.output(.message(message))) }
      index += 1
    }
    pane.receive(.output(.message(.title(activity: .idle))))
    let deck = PaneDeck()
    deck.show(pane, among: [pane])
    return deck
  }
}

/// A channel that starts nothing and says nothing: a preview's pane has no MICA.
private final class PreviewChannel: MicaChannel {
  func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {}
  func send(_ input: MicaInput) {}
  func end() {}
  var processID: pid_t? { nil }
}

/// The preview as an application: its window, and nothing else.
@MainActor
final class PreviewApp: NSObject, NSApplicationDelegate {
  private static var kept: PreviewApp?

  private let screen: String
  private var window: NSWindow?

  init(_ screen: String) {
    self.screen = screen
  }

  /// Runs the preview in place of the app; never returns. An unknown name says which exist.
  static func run(_ mode: PreviewMode) -> Never {
    guard PreviewScreens.names.contains(mode.screen) else {
      FileHandle.standardError.write(
        Data(
          "fx-macroscope: no preview screen \(mode.screen); there are: \(PreviewScreens.names.joined(separator: ", "))\n"
            .utf8))
      exit(64)
    }
    let app = NSApplication.shared
    let delegate = PreviewApp(mode.screen)
    kept = delegate
    app.delegate = delegate
    app.run()
    exit(0)
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    AppAppearance.apply(to: NSApp)
    EditorAppearance.resolve = AppAppearance.resolved
    NSWindow.allowsAutomaticWindowTabbing = false
    NSApp.setActivationPolicy(.regular)
    guard let content = PreviewScreens.make(screen) else { exit(64) }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
      styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.title = "FXMacroscope preview: \(screen)"
    window.contentView = content
    window.center()
    self.window = window
    window.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
