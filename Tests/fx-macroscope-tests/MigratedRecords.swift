import Foundation
import MacsModel

@testable import fx_macroscope

extension AppModel {
  /// Puts window records saved before 153923 (with strip columns) into the layout file as a
  /// launch reads them: through the migration `LayoutBook.attach` runs (`foldStrips`), which
  /// moves each window's columns into its selected item's row. A test that sets
  /// `layouts.windows` directly skips it, and its windows keep columns no restore reads.
  func adoptMigrated(_ records: [WindowRecord]) throws {
    var file = layouts.file
    file.windows = records
    let (folded, _) = file.foldingStrips(now: Date(), itemOf: LayoutBook.item(ofSaved:))
    try layouts.adopt(folded)
  }

  /// The row `window`'s selected item shows, read in that window.
  func selectedRow(in window: MacroWindow) -> ItemRow? {
    within(window) { selectedRow }
  }
}
