import AppKit
import MacsModel
import SwiftUI
import Testing

@testable import fx_macroscope

/// `model`'s selected row drawn in a host with no window (the sandbox's), and its column
/// markers, left to right (153923). The host is returned to keep the views alive.
@MainActor
func hostedRowMarkers(_ model: AppModel) -> (NSView, [ActiveColumnMarkerView]) {
  let host = NSHostingView(
    rootView: ItemRowView { Color.clear }
      .environment(model)
      .environment(model.macroWindow))
  host.frame = NSRect(x: 0, y: 0, width: 4000, height: 600)
  host.layoutSubtreeIfNeeded()
  var found: [ActiveColumnMarkerView] = []
  var stack: [NSView] = [host]
  while let view = stack.popLast() {
    if let marker = view as? ActiveColumnMarkerView { found.append(marker) }
    stack.append(contentsOf: view.subviews)
  }
  let markers = found.sorted {
    host.convert($0.bounds, from: $0).minX < host.convert($1.bounds, from: $1).minX
  }
  return (host, markers)
}

/// The selected row's columns whose markers take the focus once the row is drawn (a
/// ⇧⌘-clicked link's, 045514). Every column but the conversation has a marker.
@MainActor
func rowColumnsTakingFocus(_ model: AppModel) -> [RowColumn.Content] {
  let (host, markers) = hostedRowMarkers(model)
  let contents = (model.selectedRow?.columns ?? []).map(\.content).filter { $0 != .conversation }
  #expect(markers.count == contents.count, "a marker for each column but the conversation")
  return withExtendedLifetime(host) {
    zip(contents, markers).filter { $0.1.takingFocus }.map(\.0)
  }
}
