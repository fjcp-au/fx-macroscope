import AppKit
import Foundation
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The static transcript's switches (macs/tester, 21 Nov), written from the engineer's
/// brief and the code at `0214a3f`, as they stand since macs-5 (23 Nov) made it the only
/// transcript: its cap lifted, the sampling list that states the older builds' list flags,
/// and the fixture's name for the list that drew the rows. `CPUVariantsTests` and
/// `CPUVariantSamplingTests` have the rest.

// MARK: The cap

@MainActor
struct StaticTranscriptFlagTests {
  /// The flag is gone: the static transcript needs no switch.
  @Test func noKeyChoosesTheList() {
    #expect(!CPUVariants.Key.allCases.contains { $0.rawValue == "StaticTranscript" })
    #expect(!CPUVariants.Key.allCases.contains { $0.rawValue == "CPUAppKitList" })
  }

  /// Unbounded: the same whatever the override, and the same number for both.
  @Test func unboundedLiftsBothCapsWhateverTheOverride() {
    for override in [nil, 20, 50, 100, 150, 300] as [Int?] {
      let caps = PaneRowCap.caps(override: override, unbounded: true)
      #expect(caps.shown == PaneRowCap.unbounded, "override \(String(describing: override))")
      #expect(caps.hidden == PaneRowCap.unbounded, "override \(String(describing: override))")
    }
  }

  /// Not unbounded is as before, whether the flag is passed false or left out.
  @Test func notUnboundedIsTheShippedCapsAsBefore() {
    #expect(PaneRowCap.caps(override: nil, unbounded: false) == (300, 150))
    #expect(PaneRowCap.caps(override: 300, unbounded: false) == (300, 150))
    #expect(PaneRowCap.caps(override: 150, unbounded: false) == (150, 150))
    #expect(PaneRowCap.caps(override: 100, unbounded: false) == (100, 100))
    #expect(PaneRowCap.caps(override: 50, unbounded: false) == (50, 50))
    #expect(PaneRowCap.caps(override: nil) == (300, 150))
    #expect(PaneRowCap.caps(override: 50) == (50, 50))
  }

  /// No cap as a number: past any cap a transcript has, and finite with room for the rows
  /// Show Earlier adds to it (scopekit adds them to the cap, so `Int.max` would overflow).
  @Test func theUnboundedCapIsFiniteAndBeyondAnyRealOne() {
    #expect(PaneRowCap.unbounded > 300)
    #expect(PaneRowCap.unbounded > CPUVariants.rowCapRange.upperBound)
    #expect(PaneRowCap.unbounded <= Int.max / 2, "room to add the prepended rows")
    let (_, overflowed) = PaneRowCap.unbounded.addingReportingOverflow(PaneRowCap.unbounded)
    #expect(!overflowed)
  }

  /// The unbounded cap is no row cap a transcript would ever trim to: a transcript with it
  /// keeps every row it is given.
  @Test func aTranscriptWithTheUnboundedCapKeepsEveryRow() {
    let transcript = MicaTranscriptForCapTests.make(cap: PaneRowCap.unbounded)
    for index in 0..<450 { transcript.note("row \(index)") }
    #expect(transcript.entries.count == 450, "no row was trimmed")
    let capped = MicaTranscriptForCapTests.make(cap: PaneRowCap.caps(override: nil).shown)
    for index in 0..<450 { capped.note("row \(index)") }
    #expect(capped.entries.count == 300, "the shipped cap trims to 300")
  }

  // MARK: The fixture's name for the list

  @Test func theFixtureNamesTheListThatDrewTheRows() {
    #expect(CPUFixtureApp.listName(of: StaticTranscriptDocument(frame: .zero)) == "static")
    #expect(CPUFixtureApp.listName(of: NSView()) == "current")
    #expect(CPUFixtureApp.listName(of: nil) == "current")
  }

  /// By the document's type, not by its look or its owner: a plain view under either is the
  /// current list's.
  @Test func theNameIsByTheDocumentsTypeNotItsChildren() {
    let plain = NSView()
    plain.addSubview(StaticTranscriptDocument(frame: .zero))
    #expect(CPUFixtureApp.listName(of: plain) == "current")
  }
}

/// A transcript with a cap of its own.
@MainActor
private enum MicaTranscriptForCapTests {
  static func make(cap: Int) -> MicaTranscript {
    let transcript = MicaTranscript()
    transcript.maxEntries = cap
    return transcript
  }
}

// MARK: The sampling list

@MainActor
struct StaticSamplingListTests {
  /// The list flags are the case's, never a flag set's, and no longer keys.
  @Test func theListFlagsAreTheCasesNotTheSets() {
    #expect(CPUSampledList.staticFlag == "StaticTranscript")
    #expect(CPUSampledList.appKitFlag == "CPUAppKitList")
    for set in CPUFlagSet.all {
      let arguments = set.launchArguments
      #expect(!arguments.contains("-StaticTranscript"), "\(set.name)")
      #expect(!arguments.contains("-CPUAppKitList"), "\(set.name)")
    }
  }

  /// Each case states both of an older build's flags, the AppKit pair last.
  @Test func eachCaseStatesBothFlagsWithTheAppKitPairLast() {
    #expect(
      CPUSampledList.`static`.arguments == ["-StaticTranscript", "YES", "-CPUAppKitList", "NO"])
    #expect(CPUSampledList.appkit.arguments == ["-StaticTranscript", "NO", "-CPUAppKitList", "YES"])
    #expect(CPUSampledList.current.arguments == ["-StaticTranscript", "NO", "-CPUAppKitList", "NO"])
  }

  @Test func theStaticCaseIsNamedStaticAndIsTheDefault() {
    #expect(CPUSampledList(rawValue: "static") == .`static`)
    #expect(
      CPUSamplingCase(list: .`static`, rows: 300, set: "control").name == "static-300-control")
    #expect(CPUSamplingRequest("").lists == [.`static`])
    #expect(CPUSamplingRequest("rows=1000").cases.map(\.name).contains("static-1000-control"))
  }

  @Test func theOtherListWordsStillWorkForAnOlderBuild() {
    #expect(CPUSamplingRequest("list=current").lists == [.current])
    #expect(CPUSamplingRequest("list=appkit").lists == [.appkit])
    #expect(CPUSamplingRequest("list=both").lists == [.current, .appkit])
    #expect(CPUSamplingRequest("list=all").lists == CPUSampledList.allCases)
    #expect(CPUSamplingRequest("list=Static").unknown == ["list=Static"], "case matters")
  }

  /// A case is launched with its own pair last, once each, whichever list.
  @Test func aCaseIsLaunchedWithBothFlagsStatedOnce() {
    let out = URL(fileURLWithPath: "/tmp/out")
    let set = CPUFlagSet("no-forward", ["-CPUMouseMoveNoForward", "YES"])
    let run = CPUSamplingRun()
    let staticCase = run.arguments(
      for: CPUSamplingCase(list: .`static`, rows: 1000, set: set.name), set: set, out: out,
      events: .cg)
    #expect(
      Array(staticCase.suffix(4)) == ["-StaticTranscript", "YES", "-CPUAppKitList", "NO"])
    #expect(staticCase.filter { $0 == "-StaticTranscript" }.count == 1)
    #expect(staticCase.contains("-CPUMouseMoveNoForward"), "the set's own flag still goes")
  }
}
