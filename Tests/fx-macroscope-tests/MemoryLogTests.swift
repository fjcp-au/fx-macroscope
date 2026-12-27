import Testing

@testable import fx_macroscope

/// The minute's memory line (115728, rank 6): the footprint and the harness traffic.
struct MemoryLogTests {
  @Test func theFootprintIsRead() throws {
    let footprint = try #require(MemoryLog.footprint())
    #expect(footprint > 1_048_576)
  }

  @Test func theLineSaysTheFootprintAndTheTraffic() {
    let traffic = HarnessTraffic(parent: nil)
    traffic.count(events: 3, hops: 1)
    #expect(
      MemoryLog.line(footprint: 2 * 1_048_576, traffic: traffic)
        == "footprint 2.0 MB; harness lines 3, main hops 1")
    #expect(MemoryLog.line(footprint: nil, traffic: traffic).hasPrefix("footprint unknown;"))
  }

  @Test func aJumpIsMoreThanAGigabyteInAMinute() {
    let gb: UInt64 = 1 << 30
    #expect(MemoryLog.jumped(from: 4 * gb, to: 5 * gb + 1))
    #expect(!MemoryLog.jumped(from: 4 * gb, to: 5 * gb))
    #expect(!MemoryLog.jumped(from: 5 * gb, to: 4 * gb))
    #expect(!MemoryLog.jumped(from: nil, to: 9 * gb))
  }
}
