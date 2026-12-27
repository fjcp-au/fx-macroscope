import SwiftUI

/// A time in words, as long as its room allows (the navigation columns design, step 2;
/// finding 83): "21 minutes ago", then "21 min. ago", then "21m", trailing in its room. A
/// limit's lift time reads "in 30 minutes", "in 30 min.", "30m".
/// - `fits` false keeps the compact form alone: the old sidebar's fixed slots.
/// - The font, colour and help are the caller's.
struct RelativeTimeLabel: View {
  let date: Date
  let now: Date
  var lift = false
  var fits = true

  var body: some View {
    if fits {
      ViewThatFits(in: .horizontal) {
        words(.full)
        words(.short)
        words(.compact)
      }
    } else {
      words(.compact)
    }
  }

  private func words(_ style: SessionRowPresentation.TimeStyle) -> some View {
    Text(SessionRowPresentation.relativeTime(date, now: now, style: style, lift: lift))
      .lineLimit(1)
  }
}
