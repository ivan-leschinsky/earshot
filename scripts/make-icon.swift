// Draws the Earshot app icon procedurally and writes the macOS AppIcon set.
//
//   swift scripts/make-icon.swift <AppIcon.appiconset> [preview.png]
//
// Everything is vector-drawn at 1024x1024 design units and rendered natively at each
// pixel size, so small sizes stay crisp. AppKit/CoreGraphics only.

import AppKit

let canvas: CGFloat = 1024
// macOS (Big Sur and later) icon grid: an 824x824 body centered on the 1024 canvas.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let cornerRadius: CGFloat = 185.4
let glyphSize: CGFloat = 540  // the mark spans about two thirds of the body

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray,
               locations: locations)!
}

// MARK: - Shape

/// Continuous-corner rounded rect ("squircle"): the macOS icon shape. Each corner eases
/// out of the straight edge over 1.528 * radius instead of starting a circular arc.
/// Offsets are in units of the radius, measured from the corner point: `u` back along
/// the incoming edge, `v` along the outgoing edge (the curve is symmetric in u/v).
func squircle(_ rect: CGRect, radius r: CGFloat) -> CGPath {
    typealias UV = (u: CGFloat, v: CGFloat)
    let segments: [(to: UV, c1: UV?, c2: UV?)] = [
        ((1.52866483, 0), nil, nil),
        ((0.66993427, 0.06549600), (1.08849323, 0), (0.86840689, 0)),
        ((0.63149399, 0.07491100), nil, nil),
        ((0.07491100, 0.63149399), (0.37282392, 0.16905899), (0.16905899, 0.37282392)),
        ((0.06549600, 0.66993427), nil, nil),
        ((0, 1.52866483), (0, 0.86840689), (0, 1.08849323)),
    ]
    // Corners clockwise (y points up): corner point, "back" direction, "out" direction.
    let corners: [(CGPoint, CGVector, CGVector)] = [
        (CGPoint(x: rect.maxX, y: rect.maxY), CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: -1)),
        (CGPoint(x: rect.maxX, y: rect.minY), CGVector(dx: 0, dy: 1), CGVector(dx: -1, dy: 0)),
        (CGPoint(x: rect.minX, y: rect.minY), CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: 1)),
        (CGPoint(x: rect.minX, y: rect.maxY), CGVector(dx: 0, dy: -1), CGVector(dx: 1, dy: 0)),
    ]
    let path = CGMutablePath()
    for (corner, back, out) in corners {
        func p(_ uv: UV) -> CGPoint {
            CGPoint(x: corner.x + (uv.u * back.dx + uv.v * out.dx) * r,
                    y: corner.y + (uv.u * back.dy + uv.v * out.dy) * r)
        }
        for s in segments {
            if let c1 = s.c1, let c2 = s.c2 {
                path.addCurve(to: p(s.to), control1: p(c1), control2: p(c2))
            } else if path.isEmpty {
                path.move(to: p(s.to))
            } else {
                path.addLine(to: p(s.to))
            }
        }
    }
    path.closeSubpath()
    return path
}

// MARK: - Glyph

/// The mark, drawn as round-capped strokes of equal width: an ear opening to the left,
/// with a short sound waveform arriving at it. Units are arbitrary; it is fitted later.
/// `small` is the 16 px variant: just the ear with heavier strokes, since the waveform
/// bars smear into a blob at a dozen pixels.
func glyph(small: Bool) -> (path: CGPath, strokeWidth: CGFloat) {
    let path = CGMutablePath()
    let deg = CGFloat.pi / 180
    let R: CGFloat = 150  // helix radius; the ear is centered on the origin

    // Ear: helix arc over the top and down the back, curling into the lobe.
    path.addArc(center: .zero, radius: R, startAngle: 165 * deg, endAngle: -15 * deg, clockwise: true)
    path.addCurve(to: CGPoint(x: -0.05 * R, y: -1.42 * R),
                  control1: CGPoint(x: 0.82 * R, y: -0.85 * R),
                  control2: CGPoint(x: 0.42 * R, y: -1.48 * R))
    path.addCurve(to: CGPoint(x: -0.32 * R, y: -1.12 * R),
                  control1: CGPoint(x: -0.22 * R, y: -1.38 * R),
                  control2: CGPoint(x: -0.32 * R, y: -1.28 * R))

    // Inner curl (antihelix) nested under the top of the helix, turning into the canal.
    let ci = CGPoint(x: -0.02 * R, y: -0.04 * R), Ri = 0.52 * R
    path.move(to: CGPoint(x: ci.x + Ri * cos(175 * deg), y: ci.y + Ri * sin(175 * deg)))
    path.addArc(center: ci, radius: Ri, startAngle: 175 * deg, endAngle: -40 * deg, clockwise: true)

    // Waveform: bars to the left of the ear, tallest in the middle.
    let heights: [CGFloat] = small ? [] : [100, 230, 150]
    for (i, h) in heights.enumerated() {
        let x = -1.75 * R - CGFloat(heights.count - 1 - i) * 82
        path.move(to: CGPoint(x: x, y: -0.22 * R - h / 2))
        path.addLine(to: CGPoint(x: x, y: -0.22 * R + h / 2))
    }
    return (path, small ? 66 : 50)
}

// MARK: - Rendering

/// Renders the icon at `size` pixels; all geometry is in 1024 design units.
func render(size: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(size) / canvas  // shadows are in device space, so scale them by hand
    ctx.scaleBy(x: k, y: k)
    let shape = squircle(body, radius: cornerRadius)

    // Body with a soft drop shadow below it.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 24 * k, color: color(0x000000, 0.35))
    ctx.addPath(shape)
    ctx.setFillColor(color(0x2c2985))
    ctx.fillPath()
    ctx.restoreGState()

    // Background: deep indigo at the top to teal at the bottom, with a soft top highlight.
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    ctx.drawLinearGradient(gradient([color(0x2c2985), color(0x2a62ae), color(0x17a199)], [0, 0.55, 1]),
                           start: CGPoint(x: 420, y: body.maxY), end: CGPoint(x: 604, y: body.minY),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.drawRadialGradient(gradient([color(0xffffff, 0.13), color(0xffffff, 0)], [0, 1]),
                           startCenter: CGPoint(x: 512, y: body.maxY + 60), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: body.maxY + 60), endRadius: 560,
                           options: [])

    // Glyph, fitted to `glyphSize`, centered on the body and lifted with a faint shadow.
    let (mark, strokeWidth) = glyph(small: size <= 16)
    let box = mark.boundingBoxOfPath.insetBy(dx: -strokeWidth / 2, dy: -strokeWidth / 2)
    let fit = glyphSize / max(box.width, box.height)
    ctx.translateBy(x: body.midX, y: body.midY)
    ctx.scaleBy(x: fit, y: fit)
    ctx.translateBy(x: -box.midX, y: -box.midY)
    ctx.setShadow(offset: CGSize(width: 0, height: -6 * k), blur: 18 * k, color: color(0x0b1440, 0.30))
    ctx.addPath(mark)
    ctx.setLineWidth(strokeWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setStrokeColor(color(0xffffff, 0.97))
    ctx.strokePath()
    ctx.restoreGState()

    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

// MARK: - Main

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write("usage: swift make-icon.swift <AppIcon.appiconset> [preview.png]\n".data(using: .utf8)!)
    exit(1)
}
let dir = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try writePNG(render(size: points * scale), to: dir.appendingPathComponent(name))
        images.append(["filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: dir.appendingPathComponent("Contents.json"))

if args.count >= 3 {
    try writePNG(render(size: 1024), to: URL(fileURLWithPath: args[2]))
}
print("Wrote \(images.count) icons to \(dir.path)")
