import MacsModel
import SwiftUI

/// The Default Provider pane in the detail column (item 150511): the app's column header,
/// fixed over a body that scrolls, at most `PacerPaneContent.maxWidth` wide, as the
/// Providers'. One quiet section: "Global default (NAME)", ticked while this macrospace sets
/// none, then each provider, ticked when the macrospace sets it. A click sets or clears the
/// macrospace's level, and the alert reports the command. A caption names the file that sets
/// it, while one does.
struct DefaultProviderPaneView: View {
  @Environment(AppModel.self) private var model
  @State private var choices = ProviderChoices()

  static let sectionTitle = "Default provider of this macrospace"

  var body: some View {
    VStack(spacing: 0) {
      ColumnHeader(symbol: SidebarSymbols.defaultProvider) {
        ColumnHeaderTitle(title: DefaultProviderRow.title)
      } actions: {
        EmptyView()
      }
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: QuietSectionLook.sectionSpacing) {
          QuietSection(title: Self.sectionTitle, isFirst: true) { list }
        }
        .frame(maxWidth: ProvidersPaneView.maxWidth, alignment: .leading)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ColumnsBackground.swiftUI)
    .accessibilityIdentifier("default-provider-pane")
    .onAppear {
      choices = model.providerChoices()
      model.refreshMacrospaceDefaultProvider()
    }
  }

  private var list: some View {
    let controls = model.providerControls()
    return VStack(alignment: .leading, spacing: 6) {
      DefaultProviderList(
        choices: choices, level: .macrospace, canSet: controls?.canSetDefault() == true,
        isSettingElsewhere: controls?.isSettingDefault() == true
      ) { action in
        switch action {
        case .set(let name): await controls?.setDefault(name, .macrospace, model)
        case .unset: await controls?.setDefault(nil, .macrospace, model)
        }
        choices = model.providerChoices()
        model.refreshMacrospaceDefaultProvider()
      }
      if let caption = DefaultProviderRow.fileCaption(choices) {
        Text(caption).font(.caption).foregroundStyle(.secondary)
          .accessibilityIdentifier("default-provider-file")
      }
    }
  }
}
