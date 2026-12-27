import Foundation
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The static transcript's mouse variants, its sampling set, and the side state its rows
/// are rebuilt for (macs/tester, 21 Nov), written from the engineer's brief and the code at
/// `a328c34`, as they stand since macs-5 (23 Nov) made the static transcript the only one:
/// - `PaneDeck` swallows a forwarded mouse move and ends a mouse move's hit test at the
///   deck, unless `staticMouseAsSet` (`CPUStaticMouseAsSet`) says to follow
///   `mouseNoForward` and `mouseDeckHitTest` alone;
/// - `static-mouse-off` is the sampling set that turns on only that flag;
/// - `StaticRowFactory.inputs` is what makes a row be built again beside its shared rows: a
///   status row offers Show Earlier only while it is the omitted note and earlier entries
///   can be asked for. (Since macs-5 of UX wave 4 a terminal command's line shows no
///   running or ended state, only a failure, which is in its shared rows.)

// MARK: The mouse variants

struct StaticMouseVariantTests {
  /// Every combination of the three flags, as a variants value.
  private static let combinations: [(asSet: Bool, noForward: Bool, deckHitTest: Bool)] =
    (0..<8).map { bits in (bits & 1 != 0, bits & 2 != 0, bits & 4 != 0) }

  private func variants(
    asSet: Bool = false, noForward: Bool = false, deckHitTest: Bool = false
  ) -> CPUVariants {
    var variants = CPUVariants()
    variants.staticMouseAsSet = asSet
    variants.mouseNoForward = noForward
    variants.mouseDeckHitTest = deckHitTest
    return variants
  }

  /// The static transcript turns both on by default, with neither mouse flag set.
  @Test func byDefaultMovesAreSwallowedAndTheHitTestEndsAtTheDeck() {
    let none = CPUVariants()
    #expect(!none.staticMouseAsSet)
    #expect(!none.mouseNoForward && !none.mouseDeckHitTest)
    #expect(none.swallowsMouseMoves)
    #expect(none.endsMouseHitTestAtDeck)
  }

  @Test func theyAreOnWhateverTheMouseFlagsSay() {
    for noForward in [false, true] {
      for deckHitTest in [false, true] {
        let variants = variants(noForward: noForward, deckHitTest: deckHitTest)
        #expect(variants.swallowsMouseMoves, "noForward \(noForward), deck \(deckHitTest)")
        #expect(variants.endsMouseHitTestAtDeck, "noForward \(noForward), deck \(deckHitTest)")
      }
    }
  }

  /// `staticMouseAsSet`: the two follow their own flags.
  @Test func asSetTheyFollowTheMouseFlagsAlone() {
    for noForward in [false, true] {
      for deckHitTest in [false, true] {
        let variants = variants(asSet: true, noForward: noForward, deckHitTest: deckHitTest)
        #expect(variants.swallowsMouseMoves == noForward, "noForward \(noForward)")
        #expect(variants.endsMouseHitTestAtDeck == deckHitTest, "deck \(deckHitTest)")
      }
    }
    let neither = variants(asSet: true)
    #expect(!neither.swallowsMouseMoves)
    #expect(!neither.endsMouseHitTestAtDeck)
  }

  /// The whole table, once: each answer is the flag, or on without the as-set flag.
  @Test func everyCombinationOfTheThreeFlags() {
    for combination in Self.combinations {
      let variants = variants(
        asSet: combination.asSet, noForward: combination.noForward,
        deckHitTest: combination.deckHitTest)
      let takes = !combination.asSet
      #expect(variants.swallowsMouseMoves == (combination.noForward || takes), "\(combination)")
      #expect(variants.endsMouseHitTestAtDeck == (combination.deckHitTest || takes), "\(combination)")
    }
  }

  // MARK: The flag

  private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let name = "fx-macroscope-tests.static-mouse.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    try body(defaults)
  }

  @Test func theFlagIsReadFromItsKey() throws {
    #expect(CPUVariants.Key.staticMouseAsSet.rawValue == "CPUStaticMouseAsSet")
    try withDefaults { defaults in
      #expect(!CPUVariants(defaults: defaults).staticMouseAsSet, "off when nothing is set")
      defaults.set(true, forKey: "CPUStaticMouseAsSet")
      #expect(CPUVariants(defaults: defaults).staticMouseAsSet)
      defaults.set(false, forKey: "CPUStaticMouseAsSet")
      #expect(!CPUVariants(defaults: defaults).staticMouseAsSet)
    }
  }

  /// A launch argument is text.
  @Test func theFlagReadsALaunchArgumentsYesAndNo() throws {
    try withDefaults { defaults in
      defaults.set("YES", forKey: "CPUStaticMouseAsSet")
      #expect(CPUVariants(defaults: defaults).staticMouseAsSet)
      defaults.set("NO", forKey: "CPUStaticMouseAsSet")
      #expect(!CPUVariants(defaults: defaults).staticMouseAsSet)
    }
  }

  /// An older build's list flag is read as nothing.
  @Test func theOldListFlagIsIgnored() throws {
    try withDefaults { defaults in
      defaults.set("YES", forKey: "StaticTranscript")
      defaults.set("YES", forKey: "CPUStaticMouseAsSet")
      let variants = CPUVariants(defaults: defaults)
      #expect(variants.summary == ["CPUStaticMouseAsSet"])
      #expect(!variants.swallowsMouseMoves && !variants.endsMouseHitTestAtDeck)
    }
  }

  /// The flag changes nothing but the two answers: not another flag.
  @Test func theFlagAloneChangesNothingElse() {
    var variants = CPUVariants()
    variants.staticMouseAsSet = true
    var expected = CPUVariants()
    expected.staticMouseAsSet = true
    #expect(variants == expected)
    #expect(!variants.swallowsMouseMoves && !variants.endsMouseHitTestAtDeck)
  }

  @Test func theSummaryNamesTheFlagOnlyWhenItIsSet() {
    #expect(!CPUVariants().summary.contains("CPUStaticMouseAsSet"))
    var variants = CPUVariants()
    variants.staticMouseAsSet = true
    #expect(variants.summary == ["CPUStaticMouseAsSet"])
  }

  @Test func theKeyIsOneOfTheKeysOnce() {
    #expect(CPUVariants.Key.allCases.filter { $0 == .staticMouseAsSet }.count == 1)
    #expect(Set(CPUVariants.Key.allCases.map(\.rawValue)).count == CPUVariants.Key.allCases.count)
  }

  /// It is not a list flag: a case never states it for its list.
  @Test func theFlagIsNotOneOfTheListFlags() {
    for list in CPUSampledList.allCases {
      #expect(!list.arguments.contains("-CPUStaticMouseAsSet"), "\(list)")
    }
  }
}

// MARK: The sampling set

struct StaticMouseSamplingSetTests {
  private var set: CPUFlagSet? { CPUFlagSet.all.first { $0.name == "static-mouse-off" } }

  /// The arguments as a launch gets them, read back from a defaults suite.
  private func variants(reading arguments: [String]) throws -> CPUVariants {
    let name = "fx-macroscope-tests.static-mouse-set.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    for index in stride(from: 0, to: arguments.count - 1, by: 2) {
      defaults.set(arguments[index + 1], forKey: String(arguments[index].dropFirst()))
    }
    return CPUVariants(defaults: defaults)
  }

  @Test func theSetIsInTheListOfSets() throws {
    let set = try #require(set)
    #expect(CPUFlagSet.all.contains(set))
    #expect(Set(CPUFlagSet.all.map(\.name)).count == CPUFlagSet.all.count, "names stay unique")
  }

  @Test func theSetTurnsOnTheMouseFlagAlone() throws {
    let set = try #require(set)
    #expect(set.arguments == ["-CPUStaticMouseAsSet", "YES"])
  }

  /// As a launch states it, with the static case's list flags: the flag on, every other
  /// off, so the static transcript without the mouse variants it turns on.
  @Test func theSetReadsBackAsOnlyThatFlag() throws {
    let set = try #require(set)
    let variants = try variants(reading: CPUSampledList.static.arguments + set.launchArguments)
    #expect(variants.staticMouseAsSet)
    #expect(variants.summary == ["CPUStaticMouseAsSet"])
    #expect(!variants.swallowsMouseMoves && !variants.endsMouseHitTestAtDeck)
  }

  /// And the control: both on.
  @Test func theControlSwallowsTheMouse() throws {
    let control = try #require(CPUFlagSet.all.first { $0.name == "control" })
    let variants = try variants(reading: CPUSampledList.static.arguments + control.launchArguments)
    #expect(!variants.staticMouseAsSet)
    #expect(variants.swallowsMouseMoves && variants.endsMouseHitTestAtDeck)
  }

  /// No other set turns it on.
  @Test func noOtherSetTurnsTheFlagOn() {
    for other in CPUFlagSet.all where other.name != "static-mouse-off" {
      #expect(!other.arguments.contains("-CPUStaticMouseAsSet"), "\(other.name)")
      #expect(
        other.launchArguments.contains("-CPUStaticMouseAsSet")
          && other.launchArguments.firstIndex(of: "-CPUStaticMouseAsSet").map {
            other.launchArguments[$0 + 1] == "NO"
          } == true,
        "\(other.name) states it off")
    }
  }

  @Test func theSetIsStatedOnceInItsLaunch() throws {
    let set = try #require(set)
    #expect(set.launchArguments.filter { $0 == "-CPUStaticMouseAsSet" }.count == 1)
    #expect(set.launchArguments.count == CPUVariants.Key.allCases.count * 2)
  }

  // MARK: Asked for by name

  @Test func theNamedSetIsAsked() {
    let request = CPUSamplingRequest("static-mouse-off list=static")
    #expect(request.unknown.isEmpty)
    #expect(request.sets.map(\.name) == ["static-mouse-off"])
    #expect(request.lists == [.static])
    #expect(request.cases.map(\.name) == ["static-50-static-mouse-off", "static-300-static-mouse-off"])
  }

  @Test func allIncludesItAndTheSweepDoesNot() {
    #expect(CPUSamplingRequest("all").sets.map(\.name).contains("static-mouse-off"))
    #expect(!CPUFlagSet.sweep.contains("static-mouse-off"))
    #expect(!CPUSamplingRequest("").sets.map(\.name).contains("static-mouse-off"))
    #expect(!CPUSamplingRequest("sweep list=static").sets.map(\.name).contains("static-mouse-off"))
  }

  @Test func theNamedSetCanBeAskedAlongsideOthers() {
    let request = CPUSamplingRequest("control static-mouse-off list=static rows=50")
    #expect(request.unknown.isEmpty)
    #expect(request.sets.map(\.name) == ["control", "static-mouse-off"])
    #expect(request.cases.count == 2)
  }
}

// MARK: The rows' side state

@MainActor
struct StaticRowFactoryInputsTests {
  static let stamp = "2026-11-21-120000+1100"

  private let pane = ProtocolPane(activityInterval: 3600)
  private var transcript: MicaTranscript { pane.transcript }

  private func inputs(_ entry: MicaTranscript.Entry) -> StaticRowFactory.Inputs {
    StaticRowFactory.inputs(for: entry, in: pane)
  }

  // MARK: Show Earlier

  /// A transcript as a start replay leaves it, with `omitted` entries before the first
  /// shown (so Show Earlier has something to fetch), and its omitted note.
  private func replayed(omitted: Int) {
    transcript.started()
    for message: MicaMessage in [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: Self.stamp, reason: .start),
      .history(MicaRecordEntry(seq: omitted + 1, at: "t", body: .assistant(text: "first", calls: 0))),
      .historyDone(omitted: omitted),
      .title(activity: .idle),
      .prompt(percent: 1, provider: "p", conversation: "c"),
    ] {
      transcript.apply(.message(message))
    }
  }

  private func omittedNote() throws -> MicaTranscript.Entry {
    let id = try #require(transcript.omittedNoteID, "the replay left an omitted note")
    return try #require(transcript.entries.first { $0.id == id })
  }

  @Test func theOmittedNoteOffersShowEarlierWhileEarlierCanBeAskedFor() throws {
    replayed(omitted: 5)
    try #require(transcript.canLoadEarlier, "earlier entries can be asked for")
    let note = try omittedNote()
    guard case .status = note.content else {
      Issue.record("the omitted note is a status row: \(note.content)")
      return
    }
    #expect(inputs(note).showEarlier)
  }

  /// Another status row is not the omitted note.
  @Test func anotherStatusRowDoesNotOfferIt() throws {
    replayed(omitted: 5)
    try #require(transcript.canLoadEarlier)
    transcript.note("Something else happened.")
    let other = try #require(transcript.entries.last)
    guard case .status = other.content else {
      Issue.record("a note is a status row: \(other.content)")
      return
    }
    #expect(other.id != transcript.omittedNoteID)
    #expect(!inputs(other).showEarlier)
    #expect(inputs(other) == StaticRowFactory.Inputs(), "nothing else is read for a plain status row")
  }

  /// A request on its way: nothing more can be asked for until it is answered.
  @Test func theOmittedNoteStopsOfferingItWhileARequestIsOnItsWay() throws {
    replayed(omitted: 5)
    let note = try omittedNote()
    #expect(inputs(note).showEarlier)
    let request = transcript.requestEarlier()
    try #require(request != nil, "a request was made")
    #expect(!transcript.canLoadEarlier)
    #expect(!inputs(note).showEarlier)
  }

  @Test func theOmittedNoteStopsOfferingItWhenTheSessionEnds() throws {
    replayed(omitted: 5)
    let note = try omittedNote()
    #expect(inputs(note).showEarlier)
    transcript.apply(.exited(nil))
    #expect(!transcript.canLoadEarlier)
    #expect(!inputs(note).showEarlier)
  }

  /// Nothing before the first row shown: no omitted note, so no row offers it.
  @Test func withNothingOmittedNoRowOffersIt() throws {
    replayed(omitted: 0)
    #expect(transcript.omittedNoteID == nil)
    #expect(!transcript.canLoadEarlier)
    for entry in transcript.entries {
      #expect(!inputs(entry).showEarlier, "\(entry.content)")
    }
  }

  /// Only the omitted note: no other row of a replay offers it, though earlier entries can
  /// be asked for.
  @Test func onlyTheOmittedNoteOffersItInAReplay() throws {
    replayed(omitted: 5)
    try #require(transcript.canLoadEarlier)
    let note = try omittedNote()
    transcript.note("Another.")
    var offering = 0
    for entry in transcript.entries where inputs(entry).showEarlier {
      #expect(entry.id == note.id)
      offering += 1
    }
    #expect(offering == 1)
  }

  /// Offering changes the inputs, so the row is built again when it starts or stops.
  @Test func theOmittedNotesInputsChangeWhenItStopsOffering() throws {
    replayed(omitted: 5)
    let note = try omittedNote()
    let offering = inputs(note)
    _ = transcript.requestEarlier()
    #expect(offering != inputs(note))
  }
}
