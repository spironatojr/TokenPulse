#!/usr/bin/env swift
import AppKit

guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: generate_icon.swift <output.icns> <preview512.png>\n", stderr)
    exit(1)
}

let icnsOut = CommandLine.arguments[1]
let png512Out = CommandLine.arguments[2]

func drawTokenPulseAppIcon(size: CGFloat) -> NSImage {
    let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
        let s = rect.width
        let inset = s * 0.08
        let card = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)

        // Tokyo Night panel background (#1a1b26)
        let bgColor = NSColor(srgbRed: 0x1a / 255.0, green: 0x1b / 255.0, blue: 0x26 / 255.0, alpha: 1.0)
        let accentColor = NSColor(srgbRed: 0x7a / 255.0, green: 0xa2 / 255.0, blue: 0xf7 / 255.0, alpha: 1.0)
        let fgColor = NSColor(srgbRed: 0xc0 / 255.0, green: 0xca / 255.0, blue: 0xf5 / 255.0, alpha: 1.0)
        let trackColor = NSColor(srgbRed: 0xa9 / 255.0, green: 0xb1 / 255.0, blue: 0xd6 / 255.0, alpha: 0.22)

        let corner = s * 0.14
        let cardPath = NSBezierPath(roundedRect: card, xRadius: corner, yRadius: corner)
        bgColor.setFill()
        cardPath.fill()

        accentColor.setStroke()
        cardPath.lineWidth = max(2.0, s * 0.032)
        cardPath.stroke()

        // Centered TokenPulse robot silhouette
        let rSize = s * 0.48
        let rx = (s - rSize) / 2
        let ry = s * 0.17

        func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
            NSRect(x: rx + x * rSize, y: ry + y * rSize, width: w * rSize, height: h * rSize)
        }

        fgColor.setFill()
        NSBezierPath(ovalIn: rr(0.42, 0.05, 0.16, 0.16)).fill()
        NSBezierPath(roundedRect: rr(0.46, 0.18, 0.08, 0.14), xRadius: 0.02 * rSize, yRadius: 0.02 * rSize).fill()
        NSBezierPath(roundedRect: rr(0.05, 0.49, 0.11, 0.22), xRadius: 0.04 * rSize, yRadius: 0.04 * rSize).fill()
        NSBezierPath(roundedRect: rr(0.84, 0.49, 0.11, 0.22), xRadius: 0.04 * rSize, yRadius: 0.04 * rSize).fill()

        let head = NSBezierPath(roundedRect: rr(0.16, 0.30, 0.68, 0.56), xRadius: 0.22 * rSize, yRadius: 0.22 * rSize)
        head.append(NSBezierPath(ovalIn: rr(0.30, 0.48, 0.13, 0.15)))
        head.append(NSBezierPath(ovalIn: rr(0.57, 0.48, 0.13, 0.15)))
        head.windingRule = .evenOdd
        head.fill()

        // Two-bar usage meter below the robot
        let barW = s * 0.56
        let barX = (s - barW) / 2
        let barH = max(2.0, s * 0.042)
        let y1 = s * 0.70
        let y2 = s * 0.79

        trackColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: barX, y: y1, width: barW, height: barH), xRadius: barH / 2, yRadius: barH / 2).fill()
        NSBezierPath(roundedRect: NSRect(x: barX, y: y2, width: barW, height: barH), xRadius: barH / 2, yRadius: barH / 2).fill()

        accentColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: barX, y: y1, width: barW * 0.44, height: barH), xRadius: barH / 2, yRadius: barH / 2).fill()
        fgColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: barX, y: y2, width: barW * 0.68, height: barH), xRadius: barH / 2, yRadius: barH / 2).fill()

        return true
    }
    return img
}

func savePNG(_ image: NSImage, pixels: Int, to path: String) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "IconGen", code: 1)
    }
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 2)
    }
    try data.write(to: URL(fileURLWithPath: path))
}

let tmpIconset = (icnsOut as NSString).deletingLastPathComponent + "/AppIcon.iconset"
let fm = FileManager.default
try? fm.removeItem(atPath: tmpIconset)
try fm.createDirectory(atPath: tmpIconset, withIntermediateDirectories: true)

let master = drawTokenPulseAppIcon(size: 1024)
let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    try savePNG(master, pixels: px, to: "\(tmpIconset)/\(filename)")
}
try savePNG(master, pixels: 512, to: png512Out)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpIconset, "-o", icnsOut]
try proc.run()
proc.waitUntilExit()
try? fm.removeItem(atPath: tmpIconset)
exit(proc.terminationStatus)
