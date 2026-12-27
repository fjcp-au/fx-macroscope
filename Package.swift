// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "fx-macroscope",
  platforms: [
    .macOS(.v27)
  ],
  products: [
    .executable(name: "fx-macroscope", targets: ["fx-macroscope"])
  ],
  dependencies: [
    // Exact pin: SwiftTerm 2's API is in flux; upgrade deliberately.
    .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.0"),
    // The editor's text view (GPL v3; the human, 12 Nov: fine for now) and its Tree-sitter
    // highlighting (Neon, SwiftTreeSitter and the grammars come with the plugin). Used
    // only in `Editor/EditorTextComponent.swift` (fx-agents-arch's
    // `editor-sessions-design.md`: keep it behind one small part of the code). The plugin
    // is pinned by revision, its tag 0.8.1's commit: it pins Neon to a commit of a fork,
    // which SwiftPM accepts only beneath a revision pin. Upgrade deliberately.
    .package(url: "https://github.com/krzyzanowskim/STTextView", from: "2.2.2"),
    .package(
      url: "https://github.com/krzyzanowskim/STTextView-Plugin-Neon",
      revision: "5a30db4ce7908a5414e7b499e2379bdc49991cd1"),
    // What the scopes share (the wire contract with the iPhone app, the presentation, MICA's
    // and fx-macroharness's and fx-macromail's protocols): fx-scopekit, one package pinned
    // to a tagged release. `Packages/` stays on disk, unused here, until isos moves too.
    // MacsSharedSwiftUI (9.0.0) holds the SwiftUI views and colors: a file that draws a view
    // imports it (it brings MacsShared too), and the rest import plain MacsShared. FXLog
    // (24.1.0) is the suite's log file, written as `FXLog.Logger(category:)`.
    .package(url: "https://github.com/fjcp-au/fx-scopekit", exact: "30.14.0"),
  ],
  targets: [
    // The model: value types, stores, config, the macrospace walk, remote hosts and the
    // conversation index (code split F, step 2). No AppKit or SwiftUI. Cross-module API is
    // `package`.
    .target(
      name: "MacsModel",
      dependencies: [
        .product(name: "FXLog", package: "fx-scopekit"),
        .product(name: "MacroHarness", package: "fx-scopekit"),
        .product(name: "MacsSharedCore", package: "fx-scopekit"),
        .product(name: "MicroProtocol", package: "fx-scopekit"),
      ]
    ),
    // The editor's text and its keys, find and places (code split F, step 1; see
    // `docs/module-boundaries.md`). Cross-module API is `package`. The one thing it asks of
    // the app, how a colour is resolved for the dark appearance, is injected
    // (`EditorAppearance`).
    .target(
      name: "MacsEditor",
      dependencies: [
        .product(name: "STTextView", package: "STTextView"),
        .product(name: "STTextView-Plugin-Neon", package: "STTextView-Plugin-Neon"),
        .product(name: "EditorCore", package: "fx-scopekit"),
        .product(name: "MicroProtocol", package: "fx-scopekit"),
      ]
    ),
    // The shell terminal and the pane contract: `SessionPane`, `TerminalPane`, the channel
    // protocols, folder shells, escapes and helpers (code split F, step 3; see
    // `docs/module-boundaries.md`). The terminal view code lives here; the app still imports
    // SwiftTerm for its own views. Cross-module API is `package`. The harness handle a pane shows is scopekit's (`MacroHarness`).
    .target(
      name: "MacsTerminal",
      dependencies: [
        .target(name: "MacsModel"),
        .product(name: "SwiftTerm", package: "SwiftTerm"),
        .product(name: "FXLog", package: "fx-scopekit"),
        .product(name: "MacsSharedCore", package: "fx-scopekit"),
        .product(name: "MicroProtocol", package: "fx-scopekit"),
        .product(name: "MacroHarness", package: "fx-scopekit"),
        .product(name: "ShellMarks", package: "fx-scopekit"),
        .product(name: "ShellMarksSwiftTerm", package: "fx-scopekit"),
      ]
    ),
    // Helpers the test targets share: the host-window gate, the quiet window, the env gates.
    .target(
      name: "MacsTestSupport",
      path: "Tests/MacsTestSupport"
    ),
    .executableTarget(
      name: "fx-macroscope",
      dependencies: [
        .target(name: "MacsModel"),
        .target(name: "MacsEditor"),
        .target(name: "MacsTerminal"),
        .product(name: "SwiftTerm", package: "SwiftTerm"),
        .product(name: "STTextView", package: "STTextView"),
        .product(name: "STTextView-Plugin-Neon", package: "STTextView-Plugin-Neon"),
        .product(name: "EditorCore", package: "fx-scopekit"),
        .product(name: "FXLog", package: "fx-scopekit"),
        .product(name: "MacsRemoteAPI", package: "fx-scopekit"),
        .product(name: "MacsShared", package: "fx-scopekit"),
        .product(name: "MacsSharedSwiftUI", package: "fx-scopekit"),
        .product(name: "MacsSharedCore", package: "fx-scopekit"),
        .product(name: "MicroProtocol", package: "fx-scopekit"),
        .product(name: "MamaProtocol", package: "fx-scopekit"),
        .product(name: "MacroHarness", package: "fx-scopekit"),
        .product(name: "ShellMarks", package: "fx-scopekit"),
        .product(name: "ShellMarksSwiftTerm", package: "fx-scopekit"),
      ]
    ),
    .testTarget(
      name: "fx-macroscope-tests",
      dependencies: [
        .target(name: "fx-macroscope"),
        .target(name: "MacsModel"),
        .target(name: "MacsEditor"),
        .target(name: "MacsTerminal"),
        .target(name: "MacsTestSupport"),
        .product(name: "EditorCore", package: "fx-scopekit"),
        .product(name: "MacsRemoteAPI", package: "fx-scopekit"),
        .product(name: "MacsShared", package: "fx-scopekit"),
        .product(name: "MacsSharedSwiftUI", package: "fx-scopekit"),
        .product(name: "MacsSharedCore", package: "fx-scopekit"),
        .product(name: "MicroProtocol", package: "fx-scopekit"),
        .product(name: "MamaProtocol", package: "fx-scopekit"),
        .product(name: "MacroHarness", package: "fx-scopekit"),
        .product(name: "ShellMarks", package: "fx-scopekit"),
        .product(name: "ShellMarksSwiftTerm", package: "fx-scopekit"),
      ],
      // Replays of real conversation stretches for the transcript snapshots, read by
      // path (`TranscriptSnapshotHostTests`), not bundled.
      exclude: ["Fixtures"]
    ),
    // The editor's own tests: the text component, keys, find, places, visuals, peers. What
    // needs the app (menus, the viewer session, the snapshots) stays in `fx-macroscope-tests`.
    .testTarget(
      name: "MacsEditorTests",
      dependencies: [
        .target(name: "MacsEditor"),
        .target(name: "MacsTestSupport"),
        .product(name: "EditorCore", package: "fx-scopekit"),
        .product(name: "MicroProtocol", package: "fx-scopekit"),
        .product(name: "STTextView", package: "STTextView"),
      ]
    ),
    // The model's own tests: the stores, config, macrospace folder, conversation index, SSH
    // hosts and the like. What needs `AppModel` or a window stays in `fx-macroscope-tests`.
    .testTarget(
      name: "MacsModelTests",
      dependencies: [
        .target(name: "MacsModel"),
        .target(name: "MacsTestSupport"),
        .product(name: "FXLog", package: "fx-scopekit"),
        .product(name: "MacsSharedCore", package: "fx-scopekit"),
        .product(name: "MicroProtocol", package: "fx-scopekit"),
        .product(name: "MacroHarness", package: "fx-scopekit"),
      ]
    ),
    // The terminal's own tests: panes, escapes, margins, links, OSC 777, the reaper, the
    // remote cwd shim, folder shells. What needs `AppModel` stays in `fx-macroscope-tests`.
    .testTarget(
      name: "MacsTerminalTests",
      dependencies: [
        .target(name: "MacsTerminal"),
        .target(name: "MacsModel"),
        .target(name: "MacsTestSupport"),
        .product(name: "SwiftTerm", package: "SwiftTerm"),
        .product(name: "MacsSharedCore", package: "fx-scopekit"),
        .product(name: "MicroProtocol", package: "fx-scopekit"),
        .product(name: "MacroHarness", package: "fx-scopekit"),
        .product(name: "ShellMarks", package: "fx-scopekit"),
        .product(name: "ShellMarksSwiftTerm", package: "fx-scopekit"),
      ],
      path: "Tests/MacsTerminalTests"
    ),
  ]
)
