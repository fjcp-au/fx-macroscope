import EditorCore
import MacroHarness
import MacsSharedSwiftUI
import MacsSharedCore
import MicroProtocol
import SwiftUI
import MacsModel
import MacsTerminal

/// Column 0's bottom bar: Share, at the right. The usage gauge and the emergency line left it
/// in fl-macs-4: the status strip at column 1's foot keeps the bars and the words in view,
/// and the Pacer's pane has the rest. Its Open… button went on 30 Nov (backlog
/// `20261129035539`): File › Open… and ⌘O open a folder.
struct NavbarFooter: View {
  @Environment(AppModel.self) private var model
  @Environment(WindowManager.self) private var manager
  @Environment(MacroWindow.self) private var window: MacroWindow?

  var body: some View {
    model.within(window) { content }
  }

  private var content: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Spacer()
        shareButton
      }
    }
    .padding(8)
  }

  /// The window's sharing indicator, filled and bright while shared, whose popover holds the
  /// QR code (a popover, so the window stays usable).
  private var shareButton: some View {
    let shared = model.harnessSharing.isOn
    return Button {
      model.within(window) { manager.shareThroughHarness(model) }
    } label: {
      Image(systemName: shared ? "wifi.router.fill" : "wifi.router")
        .foregroundStyle(NavbarView.shareIconColor(shared: shared))
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
    }
    .buttonStyle(.borderless)
    // Greyed out, not gone, without a harness to share through (v1.46.0).
    .disabled(!model.sharesThroughHarness)
    .help(
      !model.sharesThroughHarness
        ? NavbarView.noShareNote(hasMacroSpace: model.hasMacroSpace)
        : shared ? "Shared with phone — click for the QR code" : "Share with phone…")
    .popover(
      isPresented: Binding(
        get: { model.isSharePopoverShown },
        set: { model.isSharePopoverShown = $0 }),
      arrowEdge: .top
    ) {
      HarnessSharePopoverBridge(model: model, manager: manager)
    }
  }
}

/// The AppKit sharing popover inside the sidebar's SwiftUI popover, until column 0's foot
/// is AppKit and presents it with an `NSPopover` itself (macs-7).
private struct HarnessSharePopoverBridge: NSViewControllerRepresentable {
  let model: AppModel
  let manager: WindowManager

  func makeNSViewController(context: Context) -> HarnessSharePopover {
    HarnessSharePopover(model: model, manager: manager)
  }

  func updateNSViewController(_ controller: HarnessSharePopover, context: Context) {}

  func sizeThatFits(
    _ proposal: ProposedViewSize, nsViewController controller: HarnessSharePopover,
    context: Context
  ) -> CGSize? {
    controller.view.fittingSize
  }
}
