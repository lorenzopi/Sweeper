import AppKit

let img = NSImage(size: NSSize(width: 1024, height: 1024))
img.lockFocus()
func tile(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ r: Int, _ hex: Int) {
  NSColor(
    srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
    blue: CGFloat(hex & 255) / 255, alpha: 1
  ).setFill()
  NSBezierPath(
    roundedRect: NSMakeRect(CGFloat(x), CGFloat(y), CGFloat(w), CGFloat(h)), xRadius: CGFloat(r),
    yRadius: CGFloat(r)
  ).fill()
}
tile(68, 68, 888, 888, 204, 0x121B29)
tile(195, 195, 291, 634, 52, 0x56DBC3)
tile(519, 195, 310, 235, 48, 0xF4AE59)
tile(519, 463, 310, 366, 48, 0x869BFF)
img.unlockFocus()
let bitmap = NSBitmapImageRep(data: img.tiffRepresentation!)!
var icon = Data("icns".utf8)
func length(_ size: Int) -> Data {
  var big = UInt32(size).bigEndian
  return withUnsafeBytes(of: &big) { Data($0) }
}
var entries = Data()
for (type, size) in [
  ("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256), ("ic09", 512),
  ("ic10", 1024),
] {
  let context = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.interpolationQuality = .high
  context.draw(bitmap.cgImage!, in: CGRect(x: 0, y: 0, width: size, height: size))
  let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(
    using: .png, properties: [:])!
  entries.append(Data(type.utf8))
  entries.append(length(png.count + 8))
  entries.append(png)
}
icon.append(length(entries.count + 8))
icon.append(entries)
try icon.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
