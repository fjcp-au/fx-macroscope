import AppKit
import MacsSharedSwiftUI
import MicroProtocol
import SwiftUI
import Testing

@testable import fx_macroscope
import MacsModel

/// The line limits macs 1.195.1 added after the overflow bug (fx-agents-arch backlog
/// 20261124095213, tests 20261124110444): the composer's footer notes, the usage gauge and
/// the quit wait's banner each keep their text to its lines, so no
/// text, however long, can grow the view and push the window's content off it. Each test
/// gives huge text (thousands of words, or one word thousands of letters long) and checks
/// the view is no taller than with a text a few lines long (both at the limit), or within
/// the limit's lines. Measured with an unwindowed NSHostingView's fitting size (no
/// window: runs inside the sandbox), as `ResumeStripLayoutTests` did; the banners, AppKit's
/// since macs-7, by their own fitting size at the width.
@MainActor
struct TextLimitsTests {
  private static let width: CGFloat = 320
  /// Several lines at `width` in any of these fonts: already at every limit.
  private static let long = String(repeating: "a long piece of text ", count: 12)
  /// Thousands of words.
  private static let huge = String(repeating: "a very long piece of text ", count: 400)
  /// One word of thousands of letters, which can only be cut, not wrapped.
  private static let hugeWord = String(repeating: "x", count: 5000)

  private func height(_ view: some View, width: CGFloat = width) -> CGFloat {
    let host = NSHostingView(rootView: view.frame(width: width))
    host.layoutSubtreeIfNeeded()
    return host.fittingSize.height
  }

  /// One line's height in `font`.
  private func line(_ font: Font) -> CGFloat {
    height(Text("Ag").font(font))
  }

  /// An AppKit view's height at `width`, laid out twice so its labels wrap at their width.
  private func height(_ view: NSView, width: CGFloat = width) -> CGFloat {
    view.translatesAutoresizingMaskIntoConstraints = false
    view.widthAnchor.constraint(equalToConstant: width).isActive = true
    view.layoutSubtreeIfNeeded()
    view.layoutSubtreeIfNeeded()
    return view.fittingSize.height
  }

  /// One line's height in an AppKit `font`.
  private func line(_ font: NSFont) -> CGFloat {
    ceil(NSLayoutManager().defaultLineHeight(for: font))
  }

  // MARK: The composer's footer notes

  private func notes(
    chain: String? = nil, contextPercent: Int? = nil, contextEstimate: Bool = false,
    pasteNote: String? = nil, pasteStatus: String? = nil
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      ComposerFooterNotes(
        chain: chain, contextPercent: contextPercent, contextEstimate: contextEstimate,
        cacheExpiresAt: nil, paneShown: false,
        pasteNote: pasteNote, pasteStatus: pasteStatus)
    }
  }

  @Test func aHugeChainStaysOneLine() {
    let short = height(notes(chain: "Claude Code"))
    #expect(short > 0, "the chain is drawn")
    #expect(height(notes(chain: Self.huge)) == short, "a huge chain is one line, cut")
    #expect(height(notes(chain: Self.hugeWord)) == short, "a huge word is one line, cut")
  }

  /// The context bar shares the chain's line on the Mac (scopekit's 140512, which replaced
  /// 142724's second row); a huge chain is cut first, so the line stays one.
  @Test func aHugeChainBesideTheContextBarStaysOneLine() {
    let short = height(notes(chain: "Claude Code", contextPercent: 42))
    #expect(short > 0, "the line is drawn")
    #expect(height(notes(chain: Self.huge, contextPercent: 42)) == short)
    #expect(height(notes(chain: Self.hugeWord, contextPercent: 42)) == short)
  }

  /// 175632: an estimate draws `~42%` on the same single line as a real figure, and the
  /// footer's status block spells the `~` out (scopekit's `percentText`).
  @Test func anEstimateIsOneLineWithATilde() {
    let real = height(notes(chain: "Claude Code", contextPercent: 42))
    let estimate = height(notes(chain: "Claude Code", contextPercent: 42, contextEstimate: true))
    #expect(estimate == real, "the ~ adds no line")
    // With no chain to fill the width, the footer is as wide as its text: the `~` widens it
    // only when `ComposerFooterNotes` passes the flag on.
    func width(_ view: some View) -> CGFloat { NSHostingView(rootView: view).fittingSize.width }
    #expect(
      width(notes(contextPercent: 42, contextEstimate: true))
        > width(notes(contextPercent: 42)), "the flag reaches the status block")
    #expect(ComposerStatusView.percentText(42, estimate: true) == "~42%")
    #expect(ComposerStatusView.percentText(42) == "42%")
  }

  @Test func hugePasteReportsStayWithinTheirLines() {
    let limit = CGFloat(ComposerFooterNotes.pasteLines) * line(.caption) + 1
    for text in [Self.huge, Self.hugeWord] {
      let note = height(notes(pasteNote: text))
      let warning = height(notes(pasteStatus: text))
      #expect(note <= limit, "the paste note: \(note) pt, limit \(limit)")
      #expect(warning <= limit, "the paste warning: \(warning) pt, limit \(limit)")
    }
    #expect(height(notes(pasteNote: Self.huge)) == height(notes(pasteNote: Self.long)))
    #expect(height(notes(pasteStatus: Self.huge)) == height(notes(pasteStatus: Self.long)))
  }

  @Test func everyFooterNoteHugeAtOnceStaysWithinTheLines() {
    let all = height(
      notes(chain: Self.huge, contextPercent: 42, pasteNote: Self.huge, pasteStatus: Self.huge))
    let long = height(
      notes(chain: Self.long, contextPercent: 42, pasteNote: Self.long, pasteStatus: Self.long))
    #expect(all == long, "all huge: \(all) pt, all at the limit: \(long) pt")
  }

  // MARK: The usage gauge

  private func usage(window name: String) -> UsageState {
    let now = Date()
    let usage = UsageState()
    usage.board.keep(
      MicaUsageLimits(
        source: MicaUsageLimits.claudeSubscription, observedAt: now,
        windows: [
          .init(name: name, utilization: 0.42, resetsAt: now + 3600),
          .init(name: "seven_day", utilization: 0.85, resetsAt: now + 86400 * 3),
        ],
        overage: .init(inUse: true)))
    return usage
  }

  @Test func aHugeWindowNameStaysOneLine() {
    let width: CGFloat = 240
    let short = height(UsageGaugeView(usage: usage(window: "five_hour")), width: width)
    #expect(short > 0, "the gauge is drawn")
    for name in [Self.huge, Self.hugeWord] {
      let tall = height(UsageGaugeView(usage: usage(window: name)), width: width)
      #expect(tall == short, "a huge window name is one line, cut: \(tall) pt vs \(short) pt")
    }
  }

  @Test func theOverageAndThePlaceholderStayWithinTwoLinesWhenNarrow() {
    // Their words are fixed, so a narrow sidebar stands in for a huge text.
    let narrow: CGFloat = 40
    let limit = 2 * line(.caption2) + 1
    let placeholder = height(UsageGaugeView(usage: UsageState()), width: narrow)
    #expect(placeholder > 0 && placeholder <= limit, "the placeholder: \(placeholder) pt")
    let wide = height(UsageGaugeView(usage: usage(window: "five_hour")), width: 240)
    let tight = height(UsageGaugeView(usage: usage(window: "five_hour")), width: narrow)
    #expect(tight - wide <= line(.caption2) + 1, "the overage takes one more line at most")
  }

  // MARK: The quit wait's banner

  @Test func aHugeQuitWaitMessageStaysWithinTwoLines() {
    func banner(_ message: String) -> NSView {
      quitBanner(message)
    }
    let short = height(banner("Quitting when alpha finishes its turn."))
    let long = height(banner(Self.long))
    #expect(short > 0, "the banner is drawn")
    let tall = height(banner(Self.huge))
    #expect(tall == long, "huge: \(tall) pt, at the limit: \(long) pt")
    let word = height(banner(Self.hugeWord))
    #expect(word <= long, "a huge word: \(word) pt, at the limit: \(long) pt")
    let more = CGFloat(TurnsWaitBanner.messageLines - 1) * line(TurnsWaitBanner.messageFont) + 1
    #expect(long - short <= more, "wrapping adds one line at most: \(long) vs \(short) pt")
  }

  @Test func aWaitOnHundredsOfAgentsKeepsTheBannerToTwoLines() {
    let names = (0..<300).map { "agent-with-a-long-name-\($0)" }
    let wait = TurnsWait(names: names, look: { names }, done: { _ in })
    let many = height(quitBanner(wait.message()))
    let long = height(quitBanner(Self.long))
    #expect(many == long, "300 agents: \(many) pt, at the limit: \(long) pt")
  }

  private func quitBanner(_ message: String) -> NSView {
    let banner = TurnsWaitBanner()
    banner.show(message: message, now: {}, cancel: {})
    return banner
  }
}
