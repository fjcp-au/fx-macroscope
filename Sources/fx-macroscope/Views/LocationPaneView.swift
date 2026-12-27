import MacsModel
import SwiftUI

/// The Locator's pane in the detail column (fx-agents-arch's
/// `2026-11-30-macroscope-location-screen-design.md`, loc-b): the app's column header (the
/// symbol, "Locator", the source and its note), fixed over a body that scrolls, at most
/// `PacerPaneContent.maxWidth` wide. Two quiet sections: "Agents are told" (the place in words,
/// its facts and age, and the exact `[place: …]` line; a stale place greyed; or nothing and
/// why), then "Source" (a radio list of the devices and None, where a click chooses); a
/// caption at the foot. It draws only what `LocationPanePresentation`
/// says, and redraws each minute so the age stays true. It takes a `LocationSource`
/// (`.shared` by default), observable, so it redraws as the harness reports a new place.
struct LocationPaneView: View {
  static let toldTitle = "Agents are told"
  static let sourceTitle = "Source"
  static let caption =
    "An iPhone offers its place while FXIsoscope's Settings › Location › Share Location with "
    + "Agents is on."

  var source: LocationSource = .shared

  var body: some View {
    TimelineView(.everyMinute) { context in
      let state = source.state
      let pane = LocationPanePresentation.make(state: state, now: context.date)
      VStack(spacing: 0) {
        ColumnHeader(symbol: LocationRow.symbol) {
          HStack(spacing: 6) {
            ColumnHeaderTitle(title: LocationRow.title)
            Text("\u{00B7}").foregroundStyle(.secondary)
            Text(pane.header)
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.tail)
          }
        } actions: {
          EmptyView()
        }
        Divider()
        ScrollView {
          VStack(alignment: .leading, spacing: QuietSectionLook.sectionSpacing) {
            QuietSection(title: Self.toldTitle, isFirst: true) {
              LocationToldView(told: pane.told)
            }
            .accessibilityIdentifier("location-told")
            QuietSection(title: Self.sourceTitle) {
              VStack(alignment: .leading, spacing: 10) {
                ForEach(pane.rows) { row in
                  LocationSourceRowView(row: row) { source.choose(row.action) }
                }
              }
            }
            .accessibilityIdentifier("location-source")
            Text(Self.caption)
              .font(.callout)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: PacerPaneContent<EmptyView>.maxWidth, alignment: .leading)
          .padding(20)
          .frame(maxWidth: .infinity, alignment: .leading)
          .textSelection(.enabled)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ColumnsBackground.swiftUI)
    .accessibilityIdentifier("location-pane")
  }
}

/// One row of the Source radio list, with the Providers rows' marks: `checkmark.circle.fill`
/// in the tint when chosen, `circle` in `.tertiary` otherwise; the name at `.medium`, its note
/// in `.secondary`. A click runs the row's action; the chosen row and the greyed one have none.
/// One accessibility element, a button, selected when chosen.
struct LocationSourceRowView: View {
  let row: LocationPanePresentation.SourceRow
  let choose: () -> Void

  static let chosenSymbol = "checkmark.circle.fill"
  static let otherSymbol = "circle"

  var body: some View {
    Button(action: choose) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        if row.isGreyed {
          Image(systemName: Self.otherSymbol).hidden()
        } else {
          Image(systemName: row.isChosen ? Self.chosenSymbol : Self.otherSymbol)
            .foregroundStyle(row.isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(row.name)
            .fontWeight(row.isGreyed ? .regular : .medium)
            .foregroundStyle(row.isGreyed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
          if let note = row.note {
            Text(note).font(.callout).foregroundStyle(.secondary)
          }
        }
        Spacer(minLength: 0)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(row.action == nil && !row.isChosen)
    .textSelection(.disabled)
    .help(row.help ?? "")
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(row.name)
    .accessibilityAddTraits(row.isChosen ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier(row.id)
  }
}

/// The "Agents are told" section: a place (a green mark, its words, facts and age, the line
/// in monospace, and the narrowing caption); a stale place (the reason, then the last place
/// greyed with its age, and the gone line); or nothing (the reason, and the gone line when the
/// place was withdrawn).
struct LocationToldView: View {
  let told: LocationPanePresentation.Told

  static let narrowCaption = "An agent's place setting may narrow this to the time zone, or to nothing."
  static let placeSymbol = "location.fill"
  static let nothingSymbol = "location.slash"

  var body: some View {
    switch told {
    case .place(let look, let line):
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Image(systemName: Self.placeSymbol).foregroundStyle(.green)
          placeLines(look, greyed: false)
        }
        lineText(line, style: .secondary)
        Text(Self.narrowCaption)
          .font(.caption)
          .foregroundStyle(.tertiary)
      }
    case .stale(let reason, let last, let line):
      VStack(alignment: .leading, spacing: 6) {
        reasonRow(reason)
        placeLines(last, greyed: true)
          .padding(.leading, 24)
        lineText(line, style: .tertiary)
      }
    case .nothing(let reason, let line):
      VStack(alignment: .leading, spacing: 6) {
        reasonRow(reason)
        if let line { lineText(line, style: .tertiary) }
      }
    }
  }

  private func reasonRow(_ reason: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: Self.nothingSymbol).foregroundStyle(.secondary)
      Text(reason).foregroundStyle(.secondary)
    }
  }

  /// The place's words at `.headline`, then its facts and age; all `.tertiary` when greyed.
  private func placeLines(_ look: LocationPanePresentation.PlaceLook, greyed: Bool) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(look.words)
        .font(.headline)
        .foregroundStyle(greyed ? HierarchicalShapeStyle.tertiary : .primary)
      HStack(spacing: 0) {
        Text("\(look.facts) · ")
        Text(look.age).help(look.reported)
      }
      .monospacedDigit()
      .foregroundStyle(greyed ? HierarchicalShapeStyle.tertiary : .secondary)
    }
  }

  private func lineText(_ line: String, style: HierarchicalShapeStyle) -> some View {
    Text(line)
      .font(.callout.monospaced())
      .foregroundStyle(style)
      .fixedSize(horizontal: false, vertical: true)
  }
}
