// Draws Resources/AppIcon.icns. Run from the project folder: swift scripts/make-icon.swift
import AppKit

func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

/// Drawn on Apple's 1024-point icon grid. Small sizes get two thicker bars, because three blur together.
func icon(_ pixels: Int, small: Bool) -> Data {
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    func pill(_ r: CGRect, _ radius: CGFloat, _ hex: Int) {
        c.setFillColor(color(hex))
        c.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
        c.fillPath()
    }
    pill(CGRect(x: 100, y: 100, width: 824, height: 824), 186, 0x17213A)
    let bars: [(y: CGFloat, share: CGFloat, hex: Int)] = small
        ? [(557, 0.55, 0x5AA9FF), (307, 0.85, 0xFFB547)]
        : [(614, 0.42, 0x4FD1A5), (464, 0.66, 0x5AA9FF), (314, 0.86, 0xFFB547)]
    let height: CGFloat = small ? 160 : 96, x: CGFloat = small ? 212 : 252
    for bar in bars {
        pill(CGRect(x: x, y: bar.y, width: 1024 - 2 * x, height: height), height / 2, 0x34415F)
        pill(CGRect(x: x, y: bar.y, width: (1024 - 2 * x) * bar.share, height: height), height / 2, bar.hex)
    }
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        // Without these two, macOS shrinks the 64-pixel one. With them, it puts a grey frame around the icon.
        if size * scale < 64 { continue }
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try icon(size * scale, small: size <= 32).write(to: set.appending(path: name))
    }
}
let tool = try Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"])
tool.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
