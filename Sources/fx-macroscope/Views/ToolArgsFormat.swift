import Foundation

import MacsShared
import MacsSharedCore
import MicroProtocol

/// The Mac app's name for the shared tool-row formatter: one implementation for the
/// Mac's pane and the phone's TranscriptScreen, in the package both apps link, so the
/// two screens cannot drift. `MicaAttention` is the shared `ToolAttention` (see
/// MicroProtocol's Wire.swift), so the signatures read the same as they always did.
enum ToolArgsFormat {
  /// A tool's name without the claude core's prefix: it calls MICA's tools as
  /// `mcp__mica__run-shell`, and every name match here (the headline, the shell rows,
  /// the unsandboxed label) is on the bare `run-shell`.
  static func bareName(_ tool: String) -> String {
    let prefix = "mcp__mica__"
    return tool.hasPrefix(prefix) ? String(tool.dropFirst(prefix.count)) : tool
  }

  static func headline(tool: String, args: String) -> String {
    ToolFormat.headline(tool: tool, args: args)
  }

  static func displayName(tool: String, attention: ToolAttention) -> String {
    ToolFormat.displayName(tool: tool, attention: attention)
  }

  static func expandBody(tool: String, args: String) -> [String] {
    ToolFormat.expandBody(tool: tool, args: args)
  }

  static func scriptLines(tool: String, args: String) -> [String] {
    ToolFormat.scriptLines(tool: tool, args: args)
  }

  static func shellLines(tool: String, args: String) -> [String] {
    ToolFormat.shellLines(tool: tool, args: args)
  }

  static func commandCount(tool: String, args: String) -> Int? {
    ToolFormat.commandCount(tool: tool, args: args)
  }

  static func moreCommandsText(tool: String, args: String) -> String? {
    ToolFormat.moreCommandsText(tool: tool, args: args)
  }

  static func hiddenCount(tool: String, args: String, expanded: Bool) -> Int? {
    ToolFormat.hiddenCount(tool: tool, args: args, expanded: expanded)
  }

  static func expandedLog(tool: String, args: String, log: [String]) -> [String] {
    ToolFormat.expandedLog(tool: tool, args: args, log: log)
  }

  static func emptyExpandLine(tool: String) -> String {
    ToolFormat.emptyExpandLine(tool: tool)
  }

  static func headlineOmitsArgs(tool: String) -> Bool {
    ToolFormat.headlineOmitsArgs(tool: tool)
  }

  static func normalized(_ tool: String) -> String {
    ToolFormat.normalized(tool)
  }

  static func firstLine(of args: String) -> String {
    ToolFormat.firstLine(of: args)
  }

  static func restOfArgs(afterFirstLineOf args: String) -> String {
    ToolFormat.restOfArgs(afterFirstLineOf: args)
  }

  static func parseStructured(_ text: String) -> ToolFormat.Value? {
    ToolFormat.parseStructured(text)
  }

  static func isBareScalar(_ text: String) -> Bool {
    ToolFormat.isBareScalar(text)
  }

  static func render(_ value: ToolFormat.Value, indent: String) -> [String] {
    ToolFormat.render(value, indent: indent)
  }

  static func yamlLines(from text: String) -> [String] {
    ToolFormat.yamlLines(from: text)
  }
}
