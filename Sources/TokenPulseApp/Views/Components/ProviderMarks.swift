import SwiftUI
import AppKit
import TokenPulseCore

/// Native SwiftUI vector renderer for SVG path data (supports M/m, L/l, H/h, V/v, C/c, A/a, Z/z)
/// so vector brand marks (`claude.svg`, `codex.svg`, and `agy.svg` render at exact vector sharpness.
struct SVGPathShape: Shape {
    let pathData: String
    let viewBox: CGRect

    func path(in rect: CGRect) -> Path {
        let raw = SVGPathParser.parse(pathData)
        guard viewBox.width > 0, viewBox.height > 0 else { return raw }
        let scale = min(rect.width / viewBox.width, rect.height / viewBox.height)
        let dx = rect.minX + (rect.width - viewBox.width * scale) / 2 - viewBox.minX * scale
        let dy = rect.minY + (rect.height - viewBox.height * scale) / 2 - viewBox.minY * scale
        let transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
        return raw.applying(transform)
    }
}

/// Vector SVG path definitions for the provider brand marks.
enum ProviderSVG {
    static let claudePath = "m50.228 170.321 50.357-28.257.843-2.463-.843-1.361h-2.462l-8.426-.518-28.775-.778-24.952-1.037-24.175-1.296-6.092-1.297L0 125.796l.583-3.759 5.12-3.434 7.324.648 16.202 1.101 24.304 1.685 17.629 1.037 26.118 2.722h4.148l.583-1.685-1.426-1.037-1.101-1.037-25.147-17.045-27.22-18.017-14.258-10.37-7.713-5.25-3.888-4.925-1.685-10.758 7-7.713 9.397.649 2.398.648 9.527 7.323 20.35 15.75L94.817 91.9l3.889 3.24 1.555-1.102.195-.777-1.75-2.917-14.453-26.118-15.425-26.572-6.87-11.018-1.814-6.61c-.648-2.723-1.102-4.991-1.102-7.778l7.972-10.823L71.42 0 82.05 1.426l4.472 3.888 6.61 15.101 10.694 23.786 16.591 32.34 4.861 9.592 2.592 8.879.973 2.722h1.685v-1.556l1.36-18.211 2.528-22.36 2.463-28.776.843-8.1 4.018-9.722 7.971-5.25 6.222 2.981 5.12 7.324-.713 4.73-3.046 19.768-5.962 30.98-3.889 20.739h2.268l2.593-2.593 10.499-13.934 17.628-22.036 7.778-8.749 9.073-9.657 5.833-4.601h11.018l8.1 12.055-3.628 12.443-11.342 14.388-9.398 12.184-13.48 18.147-8.426 14.518.778 1.166 2.01-.194 30.46-6.481 16.462-2.982 19.637-3.37 8.88 4.148.971 4.213-3.5 8.62-20.998 5.184-24.628 4.926-36.682 8.685-.454.324.519.648 16.526 1.555 7.065.389h17.304l32.21 2.398 8.426 5.574 5.055 6.805-.843 5.184-12.962 6.611-17.498-4.148-40.83-9.721-14-3.5h-1.944v1.167l11.666 11.406 21.387 19.314 26.767 24.887 1.36 6.157-3.434 4.86-3.63-.518-23.526-17.693-9.073-7.972-20.545-17.304h-1.36v1.814l4.73 6.935 25.017 37.59 1.296 11.536-1.814 3.76-6.481 2.268-7.13-1.297-14.647-20.544-15.1-23.138-12.185-20.739-1.49.843-7.194 77.448-3.37 3.953-7.778 2.981-6.48-4.925-3.436-7.972 3.435-15.749 4.148-20.544 3.37-16.333 3.046-20.285 1.815-6.74-.13-.454-1.49.194-15.295 20.999-23.267 31.433-18.406 19.702-4.407 1.75-7.648-3.954.713-7.064 4.277-6.286 25.47-32.405 15.36-20.092 9.917-11.6-.065-1.686h-.583L44.07 198.125l-12.055 1.555-5.185-4.86.648-7.972 2.463-2.593 20.35-13.999-.064.065Z"
    static let claudeViewBox = CGRect(x: 0, y: 0, width: 256, height: 257)
    static let claudeBrandColor = Color(red: 0xD9 / 255.0, green: 0x77 / 255.0, blue: 0x57 / 255.0)

    static let codexPath = "M8.086.457a6.105 6.105 0 013.046-.415c1.333.153 2.521.72 3.564 1.7a.117.117 0 00.107.029c1.408-.346 2.762-.224 4.061.366l.063.03.154.076c1.357.703 2.33 1.77 2.918 3.198.278.679.418 1.388.421 2.126a5.655 5.655 0 01-.18 1.631.167.167 0 00.04.155 5.982 5.982 0 011.578 2.891c.385 1.901-.01 3.615-1.183 5.14l-.182.22a6.063 6.063 0 01-2.934 1.851.162.162 0 00-.108.102c-.255.736-.511 1.364-.987 1.992-1.199 1.582-2.962 2.462-4.948 2.451-1.583-.008-2.986-.587-4.21-1.736a.145.145 0 00-.14-.032c-.518.167-1.04.191-1.604.185a5.924 5.924 0 01-2.595-.622 6.058 6.058 0 01-2.146-1.781c-.203-.269-.404-.522-.551-.821a7.74 7.74 0 01-.495-1.283 6.11 6.11 0 01-.017-3.064.166.166 0 00.008-.074.115.115 0 00-.037-.064 5.958 5.958 0 01-1.38-2.202 5.196 5.196 0 01-.333-1.589 6.915 6.915 0 01.188-2.132c.45-1.484 1.309-2.648 2.577-3.493.282-.188.55-.334.802-.438.286-.12.573-.22.861-.304a.129.129 0 00.087-.087A6.016 6.016 0 015.635 2.31C6.315 1.464 7.132.846 8.086.457zm-.804 7.85a.848.848 0 00-1.473.842l1.694 2.965-1.688 2.848a.849.849 0 001.46.864l1.94-3.272a.849.849 0 00.007-.854l-1.94-3.393zm5.446 6.24a.849.849 0 000 1.695h4.848a.849.849 0 000-1.696h-4.848z"
    static let codexViewBox = CGRect(x: 0, y: 0, width: 24, height: 24)

    static let agyPath = "M79.917,75.250 C84.583,78.750 91.583,76.417 85.167,70.000 C65.917,51.333 70.000,0.000 46.083,0.000 C22.167,0.000 26.250,51.333 7.000,70.000 C0.000,77.000 7.583,78.750 12.250,75.250 C30.333,63.000 29.167,41.417 46.083,41.417 C63.000,41.417 61.833,63.000 79.917,75.250 Z"
    static let agyViewBox = CGRect(x: 0, y: 0, width: 91.583, height: 78.750)

    static let grokPath = "M9.27 15.29l7.978-5.897c.391-.29.95-.177 1.137.272.98 2.369.542 5.215-1.41 7.169-1.951 1.954-4.667 2.382-7.149 1.406l-2.711 1.257c3.889 2.661 8.611 2.003 11.562-.953 2.341-2.344 3.066-5.539 2.388-8.42l.006.007c-.983-4.232.242-5.924 2.75-9.383.06-.082.12-.164.179-.248l-3.301 3.305v-.01L9.267 15.292M7.623 16.723c-2.792-2.67-2.31-6.801.071-9.184 1.761-1.763 4.647-2.483 7.166-1.425l2.705-1.25a7.808 7.808 0 00-1.829-1A8.975 8.975 0 005.984 5.83c-2.533 2.536-3.33 6.436-1.962 9.764 1.022 2.487-.653 4.246-2.34 6.022-.599.63-1.199 1.259-1.682 1.925l7.62-6.815"
    static let grokViewBox = CGRect(x: 0, y: 0, width: 24, height: 24)

    static let kimiPath = "M272.597333 244.522667c3.925333 0 7.125333 3.925333 7.125334 8.832v284.074666c0 7.338667 6.954667 11.477333 11.605333 6.826667l300.245333-297.813333a6.272 6.272 0 0 1 4.48-1.92h149.973334c6.741333 0 9.685333 10.496 4.437333 15.701333l-278.656 276.48c-3.968 3.925333-3.413333 11.648 1.066667 14.634667l215.552 156.032c24.021333 16.213333 50.602667 26.752 77.824 31.018666 3.626667 0.512 6.357333 4.224 6.357333 8.704v117.546667c0 5.12-3.584 9.216-7.722667 8.789333a294.741333 294.741333 0 0 1-132.565333-49.28l-249.002667-183.210666a6.058667 6.058667 0 0 0-7.850666 0.853333l-93.098667 92.373333a9.813333 9.813333 0 0 0-2.645333 6.869334v124.8c0 4.864-3.2 8.832-7.125334 8.832H169.258667c-3.925333 0-7.125333-3.968-7.125334-8.832V253.354667c0-4.906667 3.2-8.789333 7.125334-8.832h103.338666z"
    static let kimiDotPath = "M885.76 106.666667a73.856 73.856 0 0 1 0 147.712h-65.152a8.704 8.704 0 0 1-8.704-8.704V180.48c0-40.746667 33.066667-73.856 73.813333-73.856z"
    static let kimiViewBox = CGRect(x: 0, y: 0, width: 1024, height: 1024)
    static let kimiDotColor = Color(red: 0x17 / 255.0, green: 0x83 / 255.0, blue: 0xFF / 255.0)
}

struct ProviderMarkView: View {
    let providerId: String
    let theme: PulseTheme
    var size: CGFloat = 16

    var body: some View {
        let monoFill: Color = theme.isLight ? Color(red: 0.067, green: 0.067, blue: 0.067) : .white
        Group {
            switch providerId {
            case ProviderID.claude.rawValue:
                SVGPathShape(pathData: ProviderSVG.claudePath, viewBox: ProviderSVG.claudeViewBox)
                    .fill(ProviderSVG.claudeBrandColor)
            case ProviderID.codex.rawValue:
                SVGPathShape(pathData: ProviderSVG.codexPath, viewBox: ProviderSVG.codexViewBox)
                    .fill(monoFill, style: FillStyle(eoFill: true))
            case ProviderID.agy.rawValue:
                SVGPathShape(pathData: ProviderSVG.agyPath, viewBox: ProviderSVG.agyViewBox)
                    .fill(monoFill)
            case ProviderID.grok.rawValue:
                SVGPathShape(pathData: ProviderSVG.grokPath, viewBox: ProviderSVG.grokViewBox)
                    .fill(monoFill, style: FillStyle(eoFill: true))
            case ProviderID.kimi.rawValue:
                ZStack {
                    SVGPathShape(pathData: ProviderSVG.kimiPath, viewBox: ProviderSVG.kimiViewBox)
                        .fill(monoFill)
                    SVGPathShape(pathData: ProviderSVG.kimiDotPath, viewBox: ProviderSVG.kimiViewBox)
                        .fill(ProviderSVG.kimiDotColor)
                }
            default:
                AgentRobotView(color: monoFill, size: size)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Exact TokenPulse robot icon matching the top-left glyph in `ai-agents-panel.webp` (`󱚣`).
struct AgentRobotView: View {
    let color: Color
    var size: CGFloat = 24

    var body: some View {
        Canvas { ctx, canvasSize in
            let s = min(canvasSize.width, canvasSize.height)
            let ox = (canvasSize.width - s) / 2
            let oy = (canvasSize.height - s) / 2
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: ox + x * s, y: oy + y * s)
            }
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: ox + x * s, y: oy + y * s, width: w * s, height: h * s)
            }

            // Antenna bulb + stem
            let bulb = Path(ellipseIn: rect(0.43, 0.08, 0.14, 0.14))
            ctx.fill(bulb, with: .color(color))
            let stem = Path(roundedRect: rect(0.465, 0.19, 0.07, 0.13), cornerRadius: 0.02 * s)
            ctx.fill(stem, with: .color(color))

            // Side ears
            let leftEar = Path(roundedRect: rect(0.06, 0.50, 0.11, 0.20), cornerRadius: 0.04 * s)
            let rightEar = Path(roundedRect: rect(0.83, 0.50, 0.11, 0.20), cornerRadius: 0.04 * s)
            ctx.fill(leftEar, with: .color(color))
            ctx.fill(rightEar, with: .color(color))

            // Rounded head silhouette (with two cut-out eyes via even-odd fill)
            var head = Path()
            head.addRoundedRect(in: rect(0.16, 0.30, 0.68, 0.56), cornerSize: CGSize(width: 0.24 * s, height: 0.24 * s))
            // Cut-out eyes
            head.addEllipse(in: rect(0.31, 0.49, 0.13, 0.15))
            head.addEllipse(in: rect(0.56, 0.49, 0.13, 0.15))
            ctx.fill(head, with: .color(color), style: FillStyle(eoFill: true))
        }
        .frame(width: size, height: size)
    }
}

/// Generates crisp Retina NSImage for the macOS menu bar status item.
enum MenuBarIconFactory {
    static func robotImage(size: CGFloat = 17, tint: NSColor? = nil) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            let s = min(rect.width, rect.height)
            let ox = (rect.width - s) / 2
            let oy = (rect.height - s) / 2
            let fill = tint ?? NSColor.labelColor
            fill.setFill()

            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
                NSRect(x: ox + x * s, y: oy + y * s, width: w * s, height: h * s)
            }

            NSBezierPath(ovalIn: r(0.42, 0.06, 0.16, 0.16)).fill()
            NSBezierPath(roundedRect: r(0.46, 0.19, 0.08, 0.13), xRadius: 0.02 * s, yRadius: 0.02 * s).fill()
            NSBezierPath(roundedRect: r(0.04, 0.49, 0.12, 0.22), xRadius: 0.04 * s, yRadius: 0.04 * s).fill()
            NSBezierPath(roundedRect: r(0.84, 0.49, 0.12, 0.22), xRadius: 0.04 * s, yRadius: 0.04 * s).fill()

            let head = NSBezierPath(roundedRect: r(0.15, 0.29, 0.70, 0.58), xRadius: 0.24 * s, yRadius: 0.24 * s)
            head.append(NSBezierPath(ovalIn: r(0.30, 0.48, 0.14, 0.16)))
            head.append(NSBezierPath(ovalIn: r(0.56, 0.48, 0.14, 0.16)))
            head.windingRule = .evenOdd
            head.fill()
            return true
        }
        img.isTemplate = (tint == nil)
        return img
    }
}

// MARK: - Complete SVG Path Data Parser (W3C SVG 1.1)

enum SVGPathParser {
    static func parse(_ d: String) -> Path {
        var path = Path()
        let tokens = tokenize(d)
        var i = 0
        var cmd: Character = "M"
        var cur = CGPoint.zero
        var start = CGPoint.zero
        var lastControl = CGPoint.zero
        var lastCmd: Character = " "

        func hasNumber() -> Bool {
            i < tokens.count && tokens[i].number != nil
        }

        func nextNum() -> CGFloat {
            guard i < tokens.count, let v = tokens[i].number else { return 0 }
            i += 1
            return CGFloat(v)
        }

        func nextFlag() -> Bool {
            nextNum() != 0
        }

        while i < tokens.count {
            if let c = tokens[i].command {
                cmd = c
                i += 1
            }

            switch cmd {
            case "M", "m":
                let rel = (cmd == "m")
                var first = true
                while hasNumber() {
                    let x = nextNum() + (rel ? cur.x : 0)
                    let y = nextNum() + (rel ? cur.y : 0)
                    let p = CGPoint(x: x, y: y)
                    if first {
                        path.move(to: p)
                        start = p
                        first = false
                    } else {
                        path.addLine(to: p)
                    }
                    cur = p
                    lastControl = p
                    lastCmd = cmd
                }
            case "L", "l":
                let rel = (cmd == "l")
                while hasNumber() {
                    let p = CGPoint(x: nextNum() + (rel ? cur.x : 0), y: nextNum() + (rel ? cur.y : 0))
                    path.addLine(to: p)
                    cur = p
                    lastControl = p
                    lastCmd = cmd
                }
            case "H", "h":
                let rel = (cmd == "h")
                while hasNumber() {
                    let x = nextNum() + (rel ? cur.x : 0)
                    let p = CGPoint(x: x, y: cur.y)
                    path.addLine(to: p)
                    cur = p
                    lastControl = p
                    lastCmd = cmd
                }
            case "V", "v":
                let rel = (cmd == "v")
                while hasNumber() {
                    let y = nextNum() + (rel ? cur.y : 0)
                    let p = CGPoint(x: cur.x, y: y)
                    path.addLine(to: p)
                    cur = p
                    lastControl = p
                    lastCmd = cmd
                }
            case "C", "c":
                let rel = (cmd == "c")
                while hasNumber() {
                    let c1 = CGPoint(x: nextNum() + (rel ? cur.x : 0), y: nextNum() + (rel ? cur.y : 0))
                    let c2 = CGPoint(x: nextNum() + (rel ? cur.x : 0), y: nextNum() + (rel ? cur.y : 0))
                    let p = CGPoint(x: nextNum() + (rel ? cur.x : 0), y: nextNum() + (rel ? cur.y : 0))
                    path.addCurve(to: p, control1: c1, control2: c2)
                    cur = p
                    lastControl = c2
                    lastCmd = cmd
                }
            case "S", "s":
                let rel = (cmd == "s")
                while hasNumber() {
                    let c1: CGPoint
                    if lastCmd == "C" || lastCmd == "c" || lastCmd == "S" || lastCmd == "s" {
                        c1 = CGPoint(x: 2 * cur.x - lastControl.x, y: 2 * cur.y - lastControl.y)
                    } else {
                        c1 = cur
                    }
                    let c2 = CGPoint(x: nextNum() + (rel ? cur.x : 0), y: nextNum() + (rel ? cur.y : 0))
                    let p = CGPoint(x: nextNum() + (rel ? cur.x : 0), y: nextNum() + (rel ? cur.y : 0))
                    path.addCurve(to: p, control1: c1, control2: c2)
                    cur = p
                    lastControl = c2
                    lastCmd = cmd
                }
            case "A", "a":
                let rel = (cmd == "a")
                while hasNumber() {
                    let rx = nextNum()
                    let ry = nextNum()
                    let rot = nextNum()
                    let largeArc = nextFlag()
                    let sweep = nextFlag()
                    let x = nextNum() + (rel ? cur.x : 0)
                    let y = nextNum() + (rel ? cur.y : 0)
                    let target = CGPoint(x: x, y: y)
                    addArc(&path, from: cur, to: target, rx: rx, ry: ry, rotationDeg: rot, largeArc: largeArc, sweep: sweep)
                    cur = target
                    lastControl = target
                    lastCmd = cmd
                }
            case "Z", "z":
                path.closeSubpath()
                cur = start
                lastControl = start
                lastCmd = cmd
            default:
                i += 1
            }
        }
        return path
    }

    private struct Token {
        let command: Character?
        let number: Double?
    }

    private static func tokenize(_ d: String) -> [Token] {
        var result: [Token] = []
        let chars = Array(d)
        var i = 0
        var activeCmd: Character = " "
        var arcArgIndex = 0

        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace || c == "," {
                i += 1
                continue
            }
            if c.isLetter && c != "e" && c != "E" {
                result.append(Token(command: c, number: nil))
                activeCmd = c
                arcArgIndex = 0
                i += 1
                continue
            }
            // In SVG arc commands (`A`/`a`), flags at indices 3 and 4 can be single compacted digits like `01` or `00`
            if (activeCmd == "A" || activeCmd == "a") && (arcArgIndex % 7 == 3 || arcArgIndex % 7 == 4) {
                if c == "0" || c == "1" {
                    result.append(Token(command: nil, number: c == "1" ? 1 : 0))
                    arcArgIndex += 1
                    i += 1
                    continue
                }
            }

            let start = i
            if chars[i] == "+" || chars[i] == "-" { i += 1 }
            var seenDot = false
            while i < chars.count {
                let ch = chars[i]
                if ch.isNumber {
                    i += 1
                } else if ch == "." && !seenDot {
                    seenDot = true
                    i += 1
                } else if (ch == "e" || ch == "E") && i > start {
                    i += 1
                    if i < chars.count && (chars[i] == "+" || chars[i] == "-") { i += 1 }
                } else {
                    break
                }
            }
            if i > start {
                let s = String(chars[start..<i])
                if let val = Double(s) {
                    result.append(Token(command: nil, number: val))
                    arcArgIndex += 1
                }
            } else {
                i += 1
            }
        }
        return result
    }

    /// Standard W3C SVG 1.1 F.6.5 / F.6.6 elliptical arc to cubic Bezier conversion.
    private static func addArc(
        _ path: inout Path,
        from p0: CGPoint,
        to p1: CGPoint,
        rx rawRx: CGFloat,
        ry rawRy: CGFloat,
        rotationDeg: CGFloat,
        largeArc: Bool,
        sweep: Bool
    ) {
        if p0 == p1 { return }
        var rx = abs(rawRx)
        var ry = abs(rawRy)
        if rx < 1e-6 || ry < 1e-6 {
            path.addLine(to: p1)
            return
        }

        let phi = rotationDeg * .pi / 180.0
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)

        let dx2 = (p0.x - p1.x) / 2.0
        let dy2 = (p0.y - p1.y) / 2.0
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1.0 {
            let s = sqrt(lambda)
            rx *= s
            ry *= s
        }

        let rx2 = rx * rx
        let ry2 = ry * ry
        let x1p2 = x1p * x1p
        let y1p2 = y1p * y1p

        let num = max(0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2)
        let den = rx2 * y1p2 + ry2 * x1p2
        let coef = (largeArc == sweep ? -1.0 : 1.0) * sqrt(den > 0 ? num / den : 0)

        let cxp = coef * (rx * y1p / ry)
        let cyp = coef * (-ry * x1p / rx)

        let cx = cosPhi * cxp - sinPhi * cyp + (p0.x + p1.x) / 2.0
        let cy = sinPhi * cxp + cosPhi * cyp + (p0.y + p1.y) / 2.0

        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let len = sqrt(ux * ux + uy * uy) * sqrt(vx * vx + vy * vy)
            let clamped = max(-1.0, min(1.0, len > 0 ? dot / len : 0))
            let ang = acos(clamped)
            return (ux * vy - uy * vx) < 0 ? -ang : ang
        }

        let ux = (x1p - cxp) / rx
        let uy = (y1p - cyp) / ry
        let vx = (-x1p - cxp) / rx
        let vy = (-y1p - cyp) / ry

        let theta1 = angle(1, 0, ux, uy)
        var dTheta = angle(ux, uy, vx, vy)
        if !sweep && dTheta > 0 { dTheta -= 2 * .pi }
        else if sweep && dTheta < 0 { dTheta += 2 * .pi }

        let segments = max(1, Int(ceil(abs(dTheta) / (.pi / 2.0))))
        let delta = dTheta / CGFloat(segments)
        let alpha = (4.0 / 3.0) * tan(delta / 4.0)

        var t1 = theta1
        for _ in 0..<segments {
            let t2 = t1 + delta
            let cos1 = cos(t1), sin1 = sin(t1)
            let cos2 = cos(t2), sin2 = sin(t2)

            let e1x = cos1 - alpha * sin1
            let e1y = sin1 + alpha * cos1
            let e2x = cos2 + alpha * sin2
            let e2y = sin2 - alpha * cos2

            func map(_ ex: CGFloat, _ ey: CGFloat) -> CGPoint {
                let x = cosPhi * (rx * ex) - sinPhi * (ry * ey) + cx
                let y = sinPhi * (rx * ex) + cosPhi * (ry * ey) + cy
                return CGPoint(x: x, y: y)
            }

            path.addCurve(to: map(cos2, sin2), control1: map(e1x, e1y), control2: map(e2x, e2y))
            t1 = t2
        }
    }
}
