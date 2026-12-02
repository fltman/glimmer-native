// Measures the contrast of every text Glimmer draws, as drawn (taken from Drömmer's scripts/axcontrast.swift, 2026-12-02): each of the app's own windows is pictured
// (`screencapture -l`, the series' rule: only the app's own windows), each text element's frame is read through
// accessibility, and in that frame the background is the commonest colour and the text the pixel that differs most
// from it (WCAG 2.1 ratios). For scripts/test-dark.sh, under the GUI lock (Drömmer's e2e-a11y.sh runs the same tool).
//
//   axcontrast --pid 1234 --out <folder> [--prefix <file name start>] [--skip-window <title prefix>]… [--foreign <rrggbb>]
//
// --foreign: the app was launched with a system accent of that colour (e2e-a11y gives the test app alone a purple one,
// `-AppleAccentColor 5`); every pixel of its hue in the measured window is counted, and more than a few fail, since a
// user's accent must never replace the app's own (Anders, 2026-12-01). Left out: pictures (AXImage), and the band of the
// focused element's ring, which follows the user's system setting on purpose (keyboard focus is theirs to see), and a
// focused text field's inside (its insertion point and selected text are the user's colour too).
//
// Only the frontmost window is measured, and when a sheet is up only the sheet: what is behind is drawn inactive, which
// WCAG exempts. A sheet is drawn into its window's picture, so every text is placed in its top-level window's picture.
// Texts: static text, text-titled buttons and links, and fields with a value; a disabled control is exempt (WCAG), and
// so is a text not wholly in view (scrolled away or clipped). Required: 4.5 : 1, or 3 : 1 for large text (a line at
// least 30 points tall, 18-point type and up). // Prints each text below its ratio, then a summary. Exit 0: none below; 1: some; 3: refused; 2: usage.
import AppKit
import ApplicationServices

var args = Array(CommandLine.arguments.dropFirst())
func values(_ flag: String) -> [String] {
    args.indices.filter { args[$0] == flag && $0 + 1 < args.count }.map { args[$0 + 1] }
}
guard let pid = values("--pid").first.flatMap(Int32.init), let out = values("--out").first else {
    FileHandle.standardError.write(Data("usage: axcontrast --pid <pid> --out <folder> [--skip-window <prefix>]…\n".utf8)); exit(2)
}
let skipped = values("--skip-window")
let prefix = values("--prefix").first ?? ""
let foreign = values("--foreign").first.flatMap { UInt32($0, radix: 16) }
guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
    FileHandle.standardError.write(Data("axcontrast: pid \(pid) isn't the frontmost app; nothing pictured\n".utf8)); exit(3)
}
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func attr(_ e: AXUIElement, _ n: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v : nil
}
func frame(_ e: AXUIElement) -> CGRect? {
    guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return nil }
    var point = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &point)
    AXValueGetValue(s as! AXValue, .cgSize, &size)
    return CGRect(origin: point, size: size)
}

// The app's on-screen windows (CG: top-left origin in points, as accessibility).
struct Shot { let number: Int; let bounds: CGRect; let image: CGImage; let scale: CGFloat; let file: String }
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
var shots: [Shot] = []
for w in list where (w[kCGWindowOwnerPID as String] as? Int32) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
    guard let n = w[kCGWindowNumber as String] as? Int, let b = w[kCGWindowBounds as String] as? [String: Double] else { continue }
    let bounds = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
    guard bounds.width > 100, bounds.height > 60 else { continue }
    let file = "\(out)/\(prefix)window-\(n).png"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-o", "-l", "\(n)", file]
    try? p.run(); p.waitUntilExit()
    guard let image = NSImage(contentsOfFile: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
    shots.append(Shot(number: n, bounds: bounds, image: image, scale: CGFloat(image.width) / bounds.width, file: file))
}

// Pixels as sRGB bytes.
func pixels(_ image: CGImage) -> (data: [UInt8], width: Int, height: Int) {
    let w = image.width, h = image.height
    var data = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (data, w, h)
}
let pixelCache = Dictionary(uniqueKeysWithValues: shots.map { ($0.number, pixels($0.image)) })

func luminance(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Double {
    func lin(_ c: UInt8) -> Double { let v = Double(c) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
}
func ratio(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
func hex(_ c: (UInt8, UInt8, UInt8)) -> String { String(format: "#%02x%02x%02x", c.0, c.1, c.2) }

/// The commonest colour in a rectangle of a picture, and the pixel most unlike it, with their ratio.
func measure(_ shot: Shot, _ r: CGRect) -> (ratio: Double, fg: (UInt8, UInt8, UInt8), bg: (UInt8, UInt8, UInt8))? {
    guard let px = pixelCache[shot.number] else { return nil }
    let x0 = max(0, Int((r.minX - shot.bounds.minX) * shot.scale)), x1 = min(px.width, Int((r.maxX - shot.bounds.minX) * shot.scale))
    let y0 = max(0, Int((r.minY - shot.bounds.minY) * shot.scale)), y1 = min(px.height, Int((r.maxY - shot.bounds.minY) * shot.scale))
    guard x1 - x0 > 2, y1 - y0 > 2 else { return nil }
    var bins: [Int: (count: Int, r: Int, g: Int, b: Int)] = [:]
    for y in y0..<y1 { for x in x0..<x1 {
        let i = (y * px.width + x) * 4
        let key = Int(px.data[i] >> 3) << 10 | Int(px.data[i + 1] >> 3) << 5 | Int(px.data[i + 2] >> 3)
        let old = bins[key] ?? (0, 0, 0, 0)
        bins[key] = (old.count + 1, old.r + Int(px.data[i]), old.g + Int(px.data[i + 1]), old.b + Int(px.data[i + 2]))
    } }
    guard let top = bins.values.max(by: { $0.count < $1.count }) else { return nil }
    let bg = (UInt8(top.r / top.count), UInt8(top.g / top.count), UInt8(top.b / top.count))
    let lb = luminance(bg.0, bg.1, bg.2)
    var best = (0.0, bg)
    for y in y0..<y1 { for x in x0..<x1 {
        let i = (y * px.width + x) * 4
        let q = ratio(luminance(px.data[i], px.data[i + 1], px.data[i + 2]), lb)
        if q > best.0 { best = (q, (px.data[i], px.data[i + 1], px.data[i + 2])) }
    } }
    return (best.0, best.1, bg)
}

// The texts, each with the window or sheet it sits in, and every scroll area around it.
let app = AXUIElementCreateApplication(pid)
struct Found { let element: AXUIElement; let role: String; let text: String; let frame: CGRect; let container: CGRect; let containerTitle: String; let clips: [CGRect]; let window: CGRect; let inSheet: Bool }
var found: [Found] = []
var sheetIn: [CGRect] = []   // the top-level windows that have a sheet up
func walk(_ e: AXUIElement, container: (CGRect, String)?, window: CGRect?, inSheet: Bool, clips: [CGRect], depth: Int) {
    guard depth < 45 else { return }
    let role = attr(e, kAXRoleAttribute) as? String ?? ""
    var here = container, clipsHere = clips, top = window, sheet = inSheet
    if role == "AXWindow" || role == "AXSheet", let f = frame(e) { here = (f, attr(e, kAXTitleAttribute) as? String ?? "") }
    if role == "AXWindow", let f = frame(e) { top = f }
    if role == "AXSheet" { sheet = true; if let top { sheetIn.append(top) } }
    if role == "AXScrollArea", let f = frame(e) { clipsHere.append(f) }
    if let here, let top, (attr(e, kAXEnabledAttribute) as? Bool) != false, let f = frame(e), f.height >= 6, f.width >= 4 {
        let text: String? = switch role {
        case "AXStaticText": attr(e, kAXValueAttribute) as? String
        case "AXButton", "AXLink": attr(e, kAXTitleAttribute) as? String
        case "AXTextField", "AXTextArea": attr(e, kAXValueAttribute) as? String
        default: nil
        }
        if let text, !text.trimmingCharacters(in: .whitespaces).isEmpty {
            found.append(Found(element: e, role: role, text: text, frame: f, container: here.0, containerTitle: here.1, clips: clipsHere, window: top, inSheet: sheet))
        }
    }
    for k in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(k, container: here, window: top, inSheet: sheet, clips: clipsHere, depth: depth + 1) }
}
for w in (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] { walk(w, container: nil, window: nil, inSheet: false, clips: [], depth: 0) }
// The frontmost of the app's windows (CG lists front to back): the one measured.
func near(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) < 3 && abs(a.minY - b.minY) < 3 && abs(a.width - b.width) < 3 }

var measured = 0, below: [String] = []
let front = shots.first { s in found.contains { near($0.window, s.bounds) && !skipped.contains(where: $0.containerTitle.hasPrefix) } }
for t in found {
    if skipped.contains(where: { t.containerTitle.hasPrefix($0) }) { continue }
    guard let shot = front, near(t.window, shot.bounds) else { continue }
    // A sheet up: only the sheet; the window behind it is drawn inactive.
    if sheetIn.contains(where: { near($0, t.window) }) && !t.inSheet { continue }
    guard t.container.contains(t.frame), t.clips.allSatisfy({ $0.insetBy(dx: -1, dy: -1).contains(t.frame) }) else { continue }
    // A control's own border and focus ring are left out: its frame inset by 3 points.
    let r = t.role == "AXStaticText" ? t.frame : t.frame.insetBy(dx: 3, dy: 3)
    guard let m = measure(shot, r) else { continue }
    measured += 1
    let needed = t.role == "AXStaticText" && t.frame.height >= 30 ? 3.0 : 4.5
    if m.ratio + 0.005 < needed {
        below.append(String(format: "BELOW %.2f < %.1f  %@ “%@” in “%@”  text %@ on %@  at %.0f,%.0f", m.ratio, needed,
                            t.role.replacingOccurrences(of: "AX", with: ""), String(t.text.prefix(50)), t.containerTitle,
                            hex(m.fg), hex(m.bg), t.frame.minX, t.frame.minY))
    }
}
// The user's accent where the app's own belongs.
func hsv(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> (h: Double, s: Double, v: Double) {
    let r = Double(r) / 255, g = Double(g) / 255, b = Double(b) / 255
    let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
    var h = 0.0
    if d > 0 { h = mx == r ? (g - b) / d : mx == g ? 2 + (b - r) / d : 4 + (r - g) / d; h = (h * 60 + 360).truncatingRemainder(dividingBy: 360) }
    return (h, mx == 0 ? 0 : d / mx, mx)
}
var foreignFound: String?
if let foreign, let shot = front, let px = pixelCache[shot.number] {
    let want = hsv(UInt8(foreign >> 16 & 0xff), UInt8(foreign >> 8 & 0xff), UInt8(foreign & 0xff))
    var left: [CGRect] = []
    func images(_ e: AXUIElement, _ depth: Int) {
        guard depth < 45 else { return }
        if (attr(e, kAXRoleAttribute) as? String) == "AXImage", let f = frame(e) { left.append(f) }
        for k in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { images(k, depth + 1) }
    }
    for w in (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] { images(w, 0) }
    // The focus ring: only its band around the focused element's edge (8 points out, 3 in). Not the element's inside:
    // a focused list's chosen row is selection, the app's to draw (2026-12-01: leaving out the whole frame hid a purple
    // slide row).
    // The ring follows the control's shape: a capsule for a field or button (the search field's ends curve well inside
    // its frame's corners), gently rounded for a large element such as a list. Distance from the outline: 4 in, 8 out.
    func inRing(_ p: CGPoint, _ r: CGRect) -> Bool {
        let radius = r.height <= 40 ? min(r.height, r.width) / 2 : 6
        let qx = abs(p.x - r.midX) - (r.width / 2 - radius), qy = abs(p.y - r.midY) - (r.height / 2 - radius)
        let d = hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - radius
        return d >= -4 && d <= 8
    }
    var ring: CGRect?
    if let f = attr(app, kAXFocusedUIElementAttribute), let r = frame(f as! AXUIElement) {
        ring = r
        // A focused text field: its inside too. It holds only the typed text, the insertion point (drawn in the
        // user's accent since macOS 14) and selected text, all the user's own, like the ring.
        if ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(attr(f as! AXUIElement, kAXRoleAttribute) as? String ?? "") { left.append(r) }
    }
    var count = 0, box = CGRect.null
    for y in 0..<px.height { for x in 0..<px.width {
        let i = (y * px.width + x) * 4
        let c = hsv(px.data[i], px.data[i + 1], px.data[i + 2])
        guard c.s > 0.35, c.v > 0.3, abs(c.h - want.h) < 18 || abs(c.h - want.h) > 342 else { continue }
        let p = CGPoint(x: shot.bounds.minX + CGFloat(x) / shot.scale, y: shot.bounds.minY + CGFloat(y) / shot.scale)
        if left.contains(where: { $0.contains(p) }) { continue }
        if let ring, inRing(p, ring) { continue }
        count += 1; box = box.union(CGRect(origin: p, size: CGSize(width: 1, height: 1)))
    }}
    if count > 40 {
        foreignFound = String(format: "FOREIGN %d pixels in the system accent's colour (#%06x), at %.0f,%.0f %.0f×%.0f", count, foreign, box.minX, box.minY, box.width, box.height)
    }
}
if let foreignFound { print(foreignFound) }
if let front { print("PICTURE \(front.file)") }
for b in below { print(b) }
print("\(measured) texts measured in “\(front.flatMap { s in found.first { near($0.window, s.bounds) }?.containerTitle } ?? "no window")”, \(below.count) below their ratio" + (foreign == nil ? "" : foreignFound == nil ? ", none of the system accent's colour" : ", the system accent's colour shows"))
exit(below.isEmpty && foreignFound == nil ? 0 : 1)
