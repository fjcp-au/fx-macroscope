import AppKit
import MacsModel

// MARK: URL routing (`macs` handoffs)

extension WindowManager {
  /// Handles an `fx-macroscope://open` handoff, from the `macs` CLI or anything else: the
  /// path's macrospace opens in its own window (or comes forward), and the path inside it
  /// picks the microspace or conversation (`AppModel.openPath`). A path in no macrospace
  /// opens its microspace, or else its folder as a plain one, in the "(no macrospace)"
  /// window, the same way. A path that doesn't exist, or the home folder or one holding it,
  /// alerts and opens nothing.
  ///
  /// Any web page or app can send the URL, so it asks first (205002, `URLOpenGate`): a
  /// folder in no window yet before anything changes, and a known one before an agent
  /// starts. One question at a time: a URL that comes while one is up is dropped.
  func handleURL(_ url: URL) {
    guard let request = OpenRequest(url: url) else { return }
    guard !isAskingAboutURL else {
      NSSound.beep()
      return
    }
    let target = request.target(macrospaceRoot: findMacroSpaceRoot)
    let known = knownModel(for: target)
    let starting = known.flatMap { model in
      openedPath(of: request, target: target).flatMap {
        model.microspaceStartingAgent(opening: $0, conversation: request.conversation)
      }
    }
    switch URLOpenDecision.decide(target, isKnown: known != nil, startsAgent: starting != nil) {
    case .alert, .open:
      open(request, at: target)
    case .askToOpen:
      guard let folder = target.folder, ask(.open(folder)) else { return }
      open(request, at: target)
    case .askToStart:
      if let folder = starting?.url, ask(.start(in: folder)) {
        open(request, at: target)
      } else if let known, let entry = frontEntry(of: known) {
        bringForward(entry)
      }
    }
  }

  /// Opens `request` at `target`, unasked: the alert for a missing path or the home folder.
  private func open(_ request: OpenRequest, at target: OpenRequest.Target) {
    switch target {
    case .missing(let path):
      presentAlert(Self.missing(path))
    case .holdsHome(let folder):
      presentAlert(Self.holdsHome(folder))
    case .macrospace(let root):
      openMacroSpace(at: root, path: request.path, conversation: request.conversation)
    case .loneMicroSpace(let microspace):
      openLoneMicroSpace(microspace, path: request.path, conversation: request.conversation)
    case .plainFolder(let folder):
      openPlainFolder(folder, path: request.path, conversation: request.conversation)
    }
  }

  private func ask(_ question: URLOpenQuestion) -> Bool {
    isAskingAboutURL = true
    defer { isAskingAboutURL = false }
    return confirmURLOpen(question)
  }

  /// The window that already has `target`: its macrospace's, or the "(no macrospace)"
  /// window holding the microspace or folder; nil when none does.
  ///
  /// A lone microspace counts only when that very folder is in the window: one inside a
  /// folder already there is new, since opening it adds it and runs it under its own
  /// `.microspace/` (review of 205002, F1). A plain folder counts when a folder there
  /// holds it, as `openPlainFolder` then adds nothing.
  private func knownModel(for target: OpenRequest.Target) -> AppModel? {
    let model: AppModel?
    switch target {
    case .missing, .holdsHome:
      return nil
    case .macrospace(let root):
      model = models.first { $0.macrospace.map { Self.same($0.root, root) } ?? false }
    case .loneMicroSpace(let folder):
      let standard = AnonymousMacroSpace.standard(folder)
      model = models.first { $0.anonymous?.folders.contains(standard) ?? false }
    case .plainFolder(let folder):
      model = models.first {
        $0.anonymous != nil && $0.microspace(containing: Self.resolved(folder)) != nil
      }
    }
    return model.flatMap { frontEntry(of: $0) != nil ? $0 : nil }
  }

  /// The path the open hands to `AppModel.openPath`, as `openMacroSpace`,
  /// `openLoneMicroSpace` and `openPlainFolder` do: nil for a macrospace's root, which
  /// just opens.
  private func openedPath(of request: OpenRequest, target: OpenRequest.Target) -> URL? {
    if case .macrospace(let root) = target, Self.same(request.path, root) { return nil }
    return request.path
  }

  private static func same(_ a: URL, _ b: URL) -> Bool {
    resolved(a).path == resolved(b).path
  }

  private static func resolved(_ url: URL) -> URL {
    url.standardizedFileURL.resolvingSymlinksInPath()
  }
}

extension OpenRequest.Target {
  /// The folder it opens; nil for a missing path or the home folder.
  var folder: URL? {
    switch self {
    case .macrospace(let root): root
    case .loneMicroSpace(let folder), .plainFolder(let folder): folder
    case .missing, .holdsHome: nil
    }
  }
}
