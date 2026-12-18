// アイコン（紙 1 枚と虫めがね）を .iconset に描く。使い方: swift make-icon.swift <out.iconset>
import AppKit

guard CommandLine.arguments.count > 1 else {
    FileHandle.standardError.write(Data("使い方: swift make-icon.swift <out.iconset>\n".utf8))
    exit(1)
}
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let img = NSImage(size: NSSize(width: s, height: s))
    img.lockFocus()
    // 背景
    let bg = NSBezierPath(roundedRect: NSRect(x: s * 0.08, y: s * 0.08, width: s * 0.84, height: s * 0.84), xRadius: s * 0.19, yRadius: s * 0.19)
    NSColor(srgbRed: 0.16, green: 0.20, blue: 0.27, alpha: 1).setFill()
    bg.fill()
    // 紙
    let paper = NSRect(x: s * 0.27, y: s * 0.22, width: s * 0.40, height: s * 0.54)
    NSColor(srgbRed: 0.97, green: 0.97, blue: 0.96, alpha: 1).setFill()
    NSBezierPath(roundedRect: paper, xRadius: s * 0.03, yRadius: s * 0.03).fill()
    NSColor(srgbRed: 0.62, green: 0.67, blue: 0.74, alpha: 1).setFill()
    for (i, w) in [0.26, 0.20, 0.24, 0.14].enumerated() {
        NSBezierPath(rect: NSRect(x: s * 0.33, y: s * (0.64 - Double(i) * 0.08), width: s * w, height: s * 0.028)).fill()
    }
    // 虫めがね
    let lens = NSRect(x: s * 0.47, y: s * 0.24, width: s * 0.26, height: s * 0.26)
    NSColor(srgbRed: 0.98, green: 0.72, blue: 0.30, alpha: 1).setStroke()
    let ring = NSBezierPath(ovalIn: lens)
    ring.lineWidth = s * 0.045
    ring.stroke()
    let handle = NSBezierPath()
    handle.move(to: NSPoint(x: s * 0.70, y: s * 0.27))
    handle.line(to: NSPoint(x: s * 0.80, y: s * 0.17))
    handle.lineWidth = s * 0.06
    handle.lineCapStyle = .round
    handle.stroke()
    img.unlockFocus()
    let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! render(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
