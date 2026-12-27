import Foundation

/// Whether a piece of a shell's terminal bytes shows anything (110710): a printable byte or a
/// line break outside the escape sequences. The toolbox's marks, the prompt's hooks and
/// cursor or title sequences show nothing, so they don't kick the cog.
package enum ShellOutputLook {
  package static func shows(_ data: Data) -> Bool {
    let bytes = [UInt8](data)
    var i = 0
    while i < bytes.count {
      let b = bytes[i]
      guard b == 0x1B else {
        if (b >= 0x20 && b != 0x7F) || b == 0x0A || b == 0x09 { return true }
        i += 1
        continue
      }
      i += 1
      guard i < bytes.count else { break }
      switch bytes[i] {
      case 0x5D:  // OSC: up to BEL or ESC \
        i += 1
        while i < bytes.count, bytes[i] != 0x07, bytes[i] != 0x1B { i += 1 }
        if i < bytes.count { i += bytes[i] == 0x07 ? 1 : 2 }
      case 0x5B:  // CSI: up to a final byte
        i += 1
        while i < bytes.count, !(0x40...0x7E).contains(bytes[i]) { i += 1 }
        i += 1
      default: i += 1
      }
    }
    return false
  }
}
