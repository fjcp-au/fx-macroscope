import Foundation
import MicroProtocol
import Testing

@testable import MacsModel

/// `Session.status`: the one table of what a session is doing, which the navbar row and
/// the phone both map from.
struct SessionStatusTests {
  private func session(
    _ state: Session.State, stated: MicaActivity? = nil
  ) -> Session {
    var session = Session(
      id: UUID(), microspaceID: "/Users/x/proj", kind: .microAgent, ordinal: 1, createdAt: Date())
    session.state = state
    session.statedActivity = stated
    return session
  }

  @Test(arguments: [
    (MicaActivity?.none, Session.Status.running),
    (.idle, .running),
    (.working, .working),
    (.question, .waiting),
    (.approval, .approval),
    (.away, .paused),
  ])
  func aLiveMICASessionIsWhatItStated(stated: MicaActivity?, status: Session.Status) {
    #expect(session(.running, stated: stated).status == status)
  }

  @Test(arguments: [
    (Session.State.starting, Session.Status.starting),
    (.exited(code: 0), .exited(code: 0)),
    (.exited(code: 3), .exited(code: 3)),
    (.exited(code: nil), .exited(code: nil)),
    (.startFailed, .failed),
    (.inactive, .inactive),
  ])
  func theProcessStateWinsOutsideARun(state: Session.State, status: Session.Status) {
    for stated in [nil, MicaActivity.working, .question, .approval, .away] {
      #expect(session(state, stated: stated).status == status, "stale \(String(describing: stated))")
    }
  }
}
