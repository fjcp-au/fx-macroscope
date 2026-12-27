import AppKit

let pb = NSPasteboard.general
print("changeCount:", pb.changeCount)
print("general types:", (pb.types ?? []).map(\.rawValue))
for (i, item) in (pb.pasteboardItems ?? []).enumerated() {
    print("item \(i):", item.types.map(\.rawValue))
}
