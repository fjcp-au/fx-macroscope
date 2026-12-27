import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The window's AppKit sheets (macs-7), without a window: which sheet the model asks for,
/// and each sheet's controls against the model's state. `OutsideModelSheetsTests` puts
/// them up in a real window.
@MainActor
@Suite("Model sheets")
struct ModelSheetsTests {
  let manager: WindowManager
  let model: AppModel

  init() {
    manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "model-sheets-\(UUID())")!)
    model = manager.makeModel()
  }

  static let folder = URL(fileURLWithPath: "/ms/code/app")
  static let work = URL(fileURLWithPath: "/work")

  static func making(_ address: String = "app") -> AppModel.MicrospaceMaking {
    AppModel.MicrospaceMaking(folder: folder, address: address)
  }

  /// A text field's change, as typing sends it.
  static func typed(_ field: NSTextField, _ text: String) -> Notification {
    field.stringValue = text
    return Notification(name: NSControl.textDidChangeNotification, object: field)
  }

  // MARK: Which sheet

  @Test func noStateWantsNoSheet() {
    #expect(ModelSheets(model: model, manager: manager).wanted == nil)
  }

  @Test func makingAMicrospaceWantsItsSheet() {
    let sheets = ModelSheets(model: model, manager: manager)
    model.microspaceMaking = Self.making()
    #expect(sheets.wanted == .makeMicrospace(Self.folder.path))
    model.microspaceMaking = nil
    #expect(sheets.wanted == nil)
  }

  @Test func eachKindHasItsContent() {
    let sheets = ModelSheets(model: model, manager: manager)
    model.microspaceMaking = Self.making()
    #expect(sheets.content(for: .makeMicrospace(Self.folder.path)) is MakeMicrospaceSheet)
    model.microspaceMaking = nil
    #expect(sheets.content(for: .makeMicrospace(Self.folder.path)) == nil, "no state, no sheet")
  }

  // MARK: New Microspace

  @Test func createIsOffWhenBlankOrWorking() {
    model.microspaceMaking = Self.making("  ")
    let sheet = MakeMicrospaceSheet(model: model, making: Self.making("  "))
    sheet.refresh()
    #expect(!sheet.createButton.isEnabled)
    #expect(sheet.spinner.isHidden)
    model.microspaceMaking?.address = "app"
    sheet.refresh()
    #expect(sheet.createButton.isEnabled)
    #expect(sheet.heading.stringValue.contains("app"))
    model.microspaceMaking?.isMaking = true
    sheet.refresh()
    #expect(!sheet.createButton.isEnabled)
    #expect(!sheet.addressField.isEnabled)
    #expect(!sheet.spinner.isHidden)
  }

  @Test func makingShowsTheRefusal() {
    var making = Self.making()
    making.refusal = "The address is taken."
    model.microspaceMaking = making
    let sheet = MakeMicrospaceSheet(model: model, making: making)
    sheet.refresh()
    #expect(!sheet.refusal.isHidden)
    #expect(sheet.refusal.stringValue == "The address is taken.")
  }

  @Test func makingTypingAndCancel() {
    model.microspaceMaking = Self.making()
    let sheet = MakeMicrospaceSheet(model: model, making: Self.making())
    sheet.refresh()
    sheet.controlTextDidChange(Self.typed(sheet.addressField, "notes"))
    #expect(model.microspaceMaking?.address == "notes")
    sheet.cancel()
    #expect(model.microspaceMaking == nil)
  }
}
