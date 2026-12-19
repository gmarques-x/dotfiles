#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates a native macOS-style Command Center AppIcon.icns with a deep charcoal-to-emerald-slate
// continuous squircle, matte instrument card, telemetry gridlines, crisp pulse waveform, and live dot.
// Usage: swift scripts/generate-icon.swift <output.icns>

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputIcnsPath = CommandLine.arguments[1]
let fm = FileManager.default

func continuousSquircle(in rect: CGRect, cornerRadius r: CGFloat) -> CGPath {
    let clamped = min(r, min(rect.width, rect.height) / 2.0)
    let ext = min(clamped * 1.28, min(rect.width, rect.height) / 2.0)
    let c = clamped * 0.45
    let minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
    let p = CGMutablePath()
    p.move(to: CGPoint(x: minX + ext, y: minY))
    p.addLine(to: CGPoint(x: maxX - ext, y: minY))
    p.addCurve(to: CGPoint(x: maxX, y: minY + ext), control1: CGPoint(x: maxX - c, y: minY), control2: CGPoint(x: maxX, y: minY + c))
    p.addLine(to: CGPoint(x: maxX, y: maxY - ext))
    p.addCurve(to: CGPoint(x: maxX - ext, y: maxY), control1: CGPoint(x: maxX, y: maxY - c), control2: CGPoint(x: maxX - c, y: maxY))
    p.addLine(to: CGPoint(x: minX + ext, y: maxY))
    p.addCurve(to: CGPoint(x: minX, y: maxY - ext), control1: CGPoint(x: minX + c, y: maxY), control2: CGPoint(x: minX, y: maxY - c))
    p.addLine(to: CGPoint(x: minX, y: minY + ext))
    p.addCurve(to: CGPoint(x: minX + ext, y: minY), control1: CGPoint(x: minX, y: minY + c), control2: CGPoint(x: minX + c, y: minY))
    p.closeSubpath()
    return p
}

func rgba(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
        green: CGFloat((hex >> 8) & 0xFF) / 255.0,
        blue: CGFloat(hex & 0xFF) / 255.0,
        alpha: alpha
    )
}

func renderAppIcon(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.interpolationQuality = .high

    let s = CGFloat(size)
    let inset = s * 0.095
    let tileRect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let squircle = continuousSquircle(in: tileRect, cornerRadius: tileRect.width * 0.2237)
    let cs = CGColorSpaceCreateDeviceRGB()

    // Outer drop shadow
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.36).cgColor)
    cg.addPath(squircle)
    cg.setFillColor(rgba(0x1E262B).cgColor)
    cg.fillPath()
    cg.restoreGState()

    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    // Charcoal-to-emerald-slate background gradient
    if let grad = CGGradient(
        colorsSpace: cs,
        colors: [rgba(0x34464A).cgColor, rgba(0x1B2327).cgColor] as CFArray,
        locations: [0.0, 1.0]
    ) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: tileRect.midX, y: tileRect.maxY),
            end: CGPoint(x: tileRect.midX, y: tileRect.minY),
            options: []
        )
    }

    if let sheen = CGGradient(
        colorsSpace: cs,
        colors: [rgba(0xA7C080, alpha: 0.16).cgColor, rgba(0xA7C080, alpha: 0.0).cgColor] as CFArray,
        locations: [0.0, 1.0]
    ) {
        cg.drawRadialGradient(
            sheen,
            startCenter: CGPoint(x: tileRect.midX, y: tileRect.maxY - tileRect.height * 0.08),
            startRadius: 0,
            endCenter: CGPoint(x: tileRect.midX, y: tileRect.maxY - tileRect.height * 0.08),
            endRadius: tileRect.width * 0.72,
            options: []
        )
    }

    // Inner matte instrument display card
    let cardW = tileRect.width * 0.74
    let cardH = tileRect.height * 0.56
    let cardRect = CGRect(x: tileRect.midX - cardW * 0.5, y: tileRect.midY - cardH * 0.48, width: cardW, height: cardH)
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: s * 0.055, cornerHeight: s * 0.055, transform: nil)

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.025, color: rgba(0x090E11, alpha: 0.48).cgColor)
    cg.addPath(cardPath)
    cg.setFillColor(rgba(0x161D21).cgColor)
    cg.fillPath()
    cg.restoreGState()

    cg.saveGState()
    cg.addPath(cardPath)
    cg.clip()

    // Subtle horizontal telemetry gridlines
    cg.setStrokeColor(rgba(0x52646D, alpha: 0.34).cgColor)
    cg.setLineWidth(max(1.0, s * 0.008))
    for frac in [0.25, 0.50, 0.75] as [CGFloat] {
        let y = cardRect.minY + cardRect.height * frac
        cg.move(to: CGPoint(x: cardRect.minX + cardW * 0.07, y: y))
        cg.addLine(to: CGPoint(x: cardRect.maxX - cardW * 0.07, y: y))
    }
    cg.strokePath()

    // Secondary aqua curve (network throughput baseline)
    let basePts: [(CGFloat, CGFloat)] = [
        (0.06, 0.24), (0.20, 0.28), (0.34, 0.22), (0.50, 0.36),
        (0.64, 0.29), (0.78, 0.40), (0.94, 0.31)
    ]
    let baseLine = CGMutablePath()
    for (idx, pt) in basePts.enumerated() {
        let p = CGPoint(x: cardRect.minX + cardW * pt.0, y: cardRect.minY + cardH * pt.1)
        if idx == 0 { baseLine.move(to: p) } else { baseLine.addLine(to: p) }
    }
    cg.addPath(baseLine)
    cg.setStrokeColor(rgba(0x7FBBB3, alpha: 0.72).cgColor)
    cg.setLineWidth(max(1.4, s * 0.022))
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    cg.strokePath()

    // Primary pulse waveform (Activity Monitor heartbeat)
    let pulsePts: [(CGFloat, CGFloat)] = [
        (0.06, 0.48), (0.24, 0.48), (0.32, 0.62), (0.40, 0.26),
        (0.50, 0.80), (0.59, 0.34), (0.67, 0.56), (0.75, 0.48), (0.94, 0.48)
    ]
    let pulseLine = CGMutablePath()
    for (idx, pt) in pulsePts.enumerated() {
        let p = CGPoint(x: cardRect.minX + cardW * pt.0, y: cardRect.minY + cardH * pt.1)
        if idx == 0 { pulseLine.move(to: p) } else { pulseLine.addLine(to: p) }
    }

    // Soft glow under pulse
    cg.saveGState()
    cg.setShadow(offset: .zero, blur: s * 0.032, color: rgba(0xA7C080, alpha: 0.75).cgColor)
    cg.addPath(pulseLine)
    cg.setStrokeColor(rgba(0xA7C080).cgColor)
    cg.setLineWidth(max(2.0, s * 0.038))
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    cg.strokePath()
    cg.restoreGState()

    cg.restoreGState() // end card clip

    // Card inner border
    cg.addPath(cardPath)
    cg.setStrokeColor(rgba(0x83C092, alpha: 0.28).cgColor)
    cg.setLineWidth(max(1.0, s * 0.01))
    cg.strokePath()

    // Live indicator dots above display
    let dotR = max(2.0, s * 0.022)
    let dotY = cardRect.maxY + tileRect.height * 0.065
    let dotStartX = cardRect.minX + dotR * 1.4
    let dotColors: [UInt32] = [0xA7C080, 0x7FBBB3, 0xDBBC7F]
    for (i, hex) in dotColors.enumerated() {
        let cx = dotStartX + CGFloat(i) * (dotR * 3.1)
        cg.setFillColor(rgba(hex, alpha: i == 0 ? 0.96 : 0.72).cgColor)
        cg.fillEllipse(in: CGRect(x: cx - dotR, y: dotY - dotR, width: dotR * 2, height: dotR * 2))
    }

    // Squircle bevel highlight
    let bevelInset = max(0.75, s * 0.008)
    let innerRect = tileRect.insetBy(dx: bevelInset, dy: bevelInset)
    cg.addPath(continuousSquircle(in: innerRect, cornerRadius: innerRect.width * 0.2237))
    cg.setStrokeColor(rgba(0xFFFFFF, alpha: 0.22).cgColor)
    cg.setLineWidth(max(1.0, s * 0.012))
    cg.strokePath()

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let tempDir = fm.temporaryDirectory.appendingPathComponent("CommandCenterIcon-\(UUID().uuidString)")
let iconsetURL = tempDir.appendingPathComponent("AppIcon.iconset")
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tempDir) }

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
]

for (name, px) in sizes {
    let rep = renderAppIcon(size: px)
    guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
    try png.write(to: iconsetURL.appendingPathComponent(name))
}

let outIcnsURL = URL(fileURLWithPath: outputIcnsPath)
try fm.createDirectory(at: outIcnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconsetURL.path, "-o", outIcnsURL.path]
try iconutil.run()
iconutil.waitUntilExit()
if iconutil.terminationStatus != 0 { exit(1) }
print("Generated \(outIcnsURL.path)")
