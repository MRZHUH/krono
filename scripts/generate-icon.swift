#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func makeSquirclePath(in rect: CGRect, cornerRadius: CGFloat) -> CGPath {
    // Continuous macOS-style rounded rectangle approximation
    let path = CGMutablePath()
    let r = min(cornerRadius, min(rect.width, rect.height) / 2)
    let minX = rect.minX, maxX = rect.maxX
    let minY = rect.minY, maxY = rect.maxY
    let c = r * 0.55228475 * 1.15

    path.move(to: CGPoint(x: minX + r, y: minY))
    path.addLine(to: CGPoint(x: maxX - r, y: minY))
    path.addCurve(
        to: CGPoint(x: maxX, y: minY + r),
        control1: CGPoint(x: maxX - r + c, y: minY),
        control2: CGPoint(x: maxX, y: minY + r - c)
    )
    path.addLine(to: CGPoint(x: maxX, y: maxY - r))
    path.addCurve(
        to: CGPoint(x: maxX - r, y: maxY),
        control1: CGPoint(x: maxX, y: maxY - r + c),
        control2: CGPoint(x: maxX - r + c, y: maxY)
    )
    path.addLine(to: CGPoint(x: minX + r, y: maxY))
    path.addCurve(
        to: CGPoint(x: minX, y: maxY - r),
        control1: CGPoint(x: minX + r - c, y: maxY),
        control2: CGPoint(x: minX, y: maxY - r + c)
    )
    path.addLine(to: CGPoint(x: minX, y: minY + r))
    path.addCurve(
        to: CGPoint(x: minX + r, y: minY),
        control1: CGPoint(x: minX, y: minY + r - c),
        control2: CGPoint(x: minX + r - c, y: minY)
    )
    path.closeSubpath()
    return path
}

func renderIcon(size: Int) -> NSImage {
    let s = CGFloat(size)
    let image = NSImage(size: NSSize(width: s, height: s))
    image.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return image
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let margin = s * (100.0 / 1024.0)
    let cardRect = CGRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = makeSquirclePath(in: cardRect, cornerRadius: cornerRadius)

    // Outer soft shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.04,
        color: rgba(0, 0, 0, 0.45)
    )
    ctx.addPath(cardPath)
    ctx.setFillColor(rgba(0.05, 0.08, 0.16, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip inside squircle
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    // Deep midnight sapphire gradient background
    let bgColors = [
        rgba(0.07, 0.13, 0.24, 1.0),
        rgba(0.04, 0.08, 0.16, 1.0),
        rgba(0.02, 0.04, 0.09, 1.0)
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: s * 0.5, y: cardRect.maxY),
            end: CGPoint(x: s * 0.5, y: cardRect.minY),
            options: []
        )
    }

    let center = CGPoint(x: s * 0.5, y: s * 0.5)

    // Ambient center glow (cyan-indigo nebula)
    let glowColors = [
        rgba(0.10, 0.85, 0.78, 0.28),
        rgba(0.16, 0.50, 0.95, 0.14),
        rgba(0.04, 0.07, 0.15, 0.0)
    ] as CFArray
    if let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.45, 1.0]) {
        ctx.drawRadialGradient(
            glowGrad,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: cardRect.width * 0.52,
            options: []
        )
    }

    // Precision instrument rings & dial ticks
    let ringRadii: [CGFloat] = [cardRect.width * 0.39, cardRect.width * 0.255]
    for (idx, radius) in ringRadii.enumerated() {
        ctx.saveGState()
        ctx.setStrokeColor(rgba(0.45, 0.88, 0.98, idx == 0 ? 0.14 : 0.20))
        ctx.setLineWidth(s * (idx == 0 ? 0.0025 : 0.003))
        ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // 36 subtle dial tick marks around outer ring
    let tickOuter = cardRect.width * 0.405
    for idx in 0..<36 {
        let angle = CGFloat(idx) * (.pi * 2.0 / 36.0)
        let isMajor = idx % 3 == 0
        let tickInner = tickOuter - (isMajor ? cardRect.width * 0.028 : cardRect.width * 0.014)
        let p1 = CGPoint(x: center.x + cos(angle) * tickInner, y: center.y + sin(angle) * tickInner)
        let p2 = CGPoint(x: center.x + cos(angle) * tickOuter, y: center.y + sin(angle) * tickOuter)
        ctx.setStrokeColor(rgba(0.55, 0.92, 0.98, isMajor ? 0.38 : 0.16))
        ctx.setLineWidth(s * (isMajor ? 0.004 : 0.0022))
        ctx.setLineCap(.round)
        ctx.move(to: p1)
        ctx.addLine(to: p2)
        ctx.strokePath()
    }

    // Inner chronometer face glass disc
    let faceRadius = cardRect.width * 0.255
    ctx.saveGState()
    ctx.addArc(center: center, radius: faceRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.clip()
    let faceColors = [
        rgba(0.08, 0.20, 0.36, 0.88),
        rgba(0.03, 0.08, 0.18, 0.95)
    ] as CFArray
    if let faceGrad = CGGradient(colorsSpace: colorSpace, colors: faceColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            faceGrad,
            startCenter: CGPoint(x: center.x - faceRadius * 0.2, y: center.y + faceRadius * 0.3),
            startRadius: 0,
            endCenter: center,
            endRadius: faceRadius,
            options: []
        )
    }
    ctx.restoreGState()

    // Chronometer rewind arc (luminous time-history ring with rewind chevron)
    let arcRadius = cardRect.width * 0.325
    let startAngle: CGFloat = .pi * 0.82
    let endAngle: CGFloat = -.pi * 0.84
    let arcPath = CGMutablePath()
    arcPath.addArc(center: center, radius: arcRadius, startAngle: startAngle, endAngle: endAngle, clockwise: true)

    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: s * 0.022,
        color: rgba(0.18, 0.82, 1.0, 0.65)
    )
    ctx.addPath(arcPath)
    ctx.setLineWidth(s * 0.024)
    ctx.setLineCap(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let arcStrokeColors = [
        rgba(0.20, 0.96, 0.80, 1.0),
        rgba(0.22, 0.68, 1.0, 1.0),
        rgba(0.45, 0.42, 1.0, 1.0)
    ] as CFArray
    if let arcGrad = CGGradient(colorsSpace: colorSpace, colors: arcStrokeColors, locations: [0.0, 0.5, 1.0]) {
        ctx.drawLinearGradient(
            arcGrad,
            start: CGPoint(x: center.x - arcRadius, y: center.y + arcRadius),
            end: CGPoint(x: center.x + arcRadius, y: center.y - arcRadius),
            options: []
        )
    }
    ctx.restoreGState()

    // Counter-clockwise rewind chevron tip at startAngle
    let tipCenter = CGPoint(
        x: center.x + cos(startAngle) * arcRadius,
        y: center.y + sin(startAngle) * arcRadius
    )
    let arrowSize = s * 0.044
    let arrowPath = CGMutablePath()
    arrowPath.move(to: CGPoint(x: tipCenter.x - arrowSize * 0.35, y: tipCenter.y + arrowSize * 0.95))
    arrowPath.addLine(to: CGPoint(x: tipCenter.x - arrowSize * 0.85, y: tipCenter.y - arrowSize * 0.25))
    arrowPath.addLine(to: CGPoint(x: tipCenter.x + arrowSize * 0.55, y: tipCenter.y - arrowSize * 0.30))

    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: s * 0.018,
        color: rgba(0.24, 0.96, 0.82, 0.85)
    )
    ctx.addPath(arrowPath)
    ctx.setStrokeColor(rgba(0.35, 0.98, 0.85, 1.0))
    ctx.setLineWidth(s * 0.021)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Live telemetry pulse waveform across the chronometer dial
    let wavePath = CGMutablePath()
    let wLeft = center.x - cardRect.width * 0.24
    let wSpan = cardRect.width * 0.48
    let pts: [(CGFloat, CGFloat)] = [
        (0.00, 0.00),
        (0.20, 0.00),
        (0.30, 0.045),
        (0.39, -0.075),
        (0.49, 0.145),
        (0.59, -0.105),
        (0.69, 0.045),
        (0.79, 0.00),
        (1.00, 0.00)
    ]
    for (idx, pt) in pts.enumerated() {
        let point = CGPoint(x: wLeft + wSpan * pt.0, y: center.y + cardRect.height * pt.1)
        if idx == 0 {
            wavePath.move(to: point)
        } else {
            wavePath.addLine(to: point)
        }
    }

    // Soft neon glow behind waveform
    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: s * 0.022,
        color: rgba(0.20, 0.98, 0.82, 0.95)
    )
    ctx.addPath(wavePath)
    ctx.setStrokeColor(rgba(0.42, 1.0, 0.90, 1.0))
    ctx.setLineWidth(s * 0.021)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    // Crisp bright white-cyan core of waveform
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.addPath(wavePath)
    ctx.setStrokeColor(rgba(0.92, 1.0, 1.0, 1.0))
    ctx.setLineWidth(s * 0.0085)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Soft specular glass reflection inside upper-left of dial
    let specCenter = CGPoint(x: center.x - faceRadius * 0.38, y: center.y + faceRadius * 0.42)
    let specColors = [
        rgba(1.0, 1.0, 1.0, 0.36),
        rgba(0.65, 0.96, 1.0, 0.10),
        rgba(1.0, 1.0, 1.0, 0.0)
    ] as CFArray
    if let specGrad = CGGradient(colorsSpace: colorSpace, colors: specColors, locations: [0.0, 0.5, 1.0]) {
        ctx.drawRadialGradient(
            specGrad,
            startCenter: specCenter,
            startRadius: 0,
            endCenter: specCenter,
            endRadius: faceRadius * 0.34,
            options: []
        )
    }

    // Subtle top glass sheen across squircle
    let sheenColors = [
        rgba(1.0, 1.0, 1.0, 0.12),
        rgba(1.0, 1.0, 1.0, 0.0)
    ] as CFArray
    if let sheenGrad = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            sheenGrad,
            start: CGPoint(x: s * 0.5, y: cardRect.maxY),
            end: CGPoint(x: s * 0.5, y: cardRect.maxY - cardRect.height * 0.35),
            options: []
        )
    }

    // Crisp inner glass bezel stroke
    ctx.addPath(cardPath)
    ctx.setStrokeColor(rgba(0.75, 0.90, 1.0, 0.28))
    ctx.setLineWidth(s * 0.008)
    ctx.strokePath()

    ctx.restoreGState()
    image.unlockFocus()
    return image
}

func writePNG(_ image: NSImage, to url: URL, pixelSize: Int) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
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
    rep.size = NSSize(width: pixelSize, height: pixelSize)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(
        in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize),
        from: NSRect(origin: .zero, size: image.size),
        operation: .copy,
        fraction: 1.0
    )
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 2)
    }
    try data.write(to: url)
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path> [preview-png-path]\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: args[1])
let previewPNG = args.count >= 3 ? URL(fileURLWithPath: args[2]) : nil

let fm = FileManager.default
let tmpDir = fm.temporaryDirectory.appendingPathComponent("krono-icon-\(UUID().uuidString)")
let iconsetDir = tmpDir.appendingPathComponent("AppIcon.iconset")
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmpDir) }

let master = renderIcon(size: 1024)
if let previewPNG {
    try writePNG(master, to: previewPNG, pixelSize: 1024)
}

let entries: [(String, Int)] = [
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

for (filename, px) in entries {
    let img = px <= 64 ? renderIcon(size: px) : master
    try writePNG(img, to: iconsetDir.appendingPathComponent(filename), pixelSize: px)
}

try fm.createDirectory(at: outputICNS.deletingLastPathComponent(), withIntermediateDirectories: true)
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputICNS.path]
try proc.run()
proc.waitUntilExit()
if proc.terminationStatus != 0 {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}
print("Generated \(outputICNS.path)")
