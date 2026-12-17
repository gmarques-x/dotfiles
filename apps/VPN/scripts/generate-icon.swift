#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates a native macOS-style VPN AppIcon.icns with a blue-to-teal gradient squircle and layered shield glyph.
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

    let minX = rect.minX, maxX = rect.maxX
    let minY = rect.minY, maxY = rect.maxY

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

func shieldPath(in rect: CGRect) -> CGPath {
    let p = CGMutablePath()
    let midX = rect.midX
    let topY = rect.maxY
    let shoulderY = rect.minY + rect.height * 0.80
    let waistY = rect.minY + rect.height * 0.41
    let bottomY = rect.minY

    p.move(to: CGPoint(x: midX, y: topY))
    p.addLine(to: CGPoint(x: rect.maxX, y: shoulderY))
    p.addCurve(
        to: CGPoint(x: midX, y: bottomY),
        control1: CGPoint(x: rect.maxX, y: waistY),
        control2: CGPoint(x: midX + rect.width * 0.24, y: bottomY + rect.height * 0.14)
    )
    p.addCurve(
        to: CGPoint(x: rect.minX, y: shoulderY),
        control1: CGPoint(x: midX - rect.width * 0.24, y: bottomY + rect.height * 0.14),
        control2: CGPoint(x: rect.minX, y: waistY)
    )
    p.closeSubpath()
    return p
}

func rgba(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func renderAppIcon(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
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

    // Soft macOS icon drop shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.015),
        blur: s * 0.03,
        color: NSColor.black.withAlphaComponent(0.32).cgColor
    )
    cg.addPath(squircle)
    cg.setFillColor(rgba(0x0D6E9E).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Clipped squircle body with macOS blue-to-teal vertical gradient (#2196F3 -> #0D6E9E)
    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    if let grad = CGGradient(
        colorsSpace: cs,
        colors: [rgba(0x2196F3).cgColor, rgba(0x0D6E9E).cgColor] as CFArray,
        locations: [0.0, 1.0]
    ) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: tileRect.midX, y: tileRect.maxY),
            end: CGPoint(x: tileRect.midX, y: tileRect.minY),
            options: []
        )
    }

    // Subtle top ambient sheen for dimensional macOS finish
    if let sheen = CGGradient(
        colorsSpace: cs,
        colors: [rgba(0xFFFFFF, alpha: 0.16).cgColor, rgba(0xFFFFFF, alpha: 0.0).cgColor] as CFArray,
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

    // Outer translucent shield backing layer for subtle depth
    let backShieldW = tileRect.width * 0.56
    let backShieldH = tileRect.height * 0.62
    let backShieldRect = CGRect(
        x: tileRect.midX - backShieldW * 0.5,
        y: tileRect.midY - backShieldH * 0.51,
        width: backShieldW,
        height: backShieldH
    )
    let backShield = shieldPath(in: backShieldRect)
    cg.addPath(backShield)
    cg.setFillColor(rgba(0xFFFFFF, alpha: 0.22).cgColor)
    cg.fillPath()

    // Crisp foreground white shield
    let shieldW = tileRect.width * 0.46
    let shieldH = tileRect.height * 0.52
    let shieldRect = CGRect(
        x: tileRect.midX - shieldW * 0.5,
        y: tileRect.midY - shieldH * 0.51,
        width: shieldW,
        height: shieldH
    )
    let shield = shieldPath(in: shieldRect)

    // Soft shadow beneath foreground white shield
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.012),
        blur: s * 0.025,
        color: rgba(0x063B57, alpha: 0.36).cgColor
    )
    cg.addPath(shield)
    cg.setFillColor(rgba(0xFFFFFF).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Transparency layer so the keyhole cuts cleanly through the white shield to the gradient below
    cg.beginTransparencyLayer(auxiliaryInfo: nil)
    cg.saveGState()
    cg.addPath(shield)
    cg.clip()

    if let shieldGrad = CGGradient(
        colorsSpace: cs,
        colors: [rgba(0xFFFFFF).cgColor, rgba(0xE8F5FC).cgColor] as CFArray,
        locations: [0.0, 1.0]
    ) {
        cg.drawLinearGradient(
            shieldGrad,
            start: CGPoint(x: shieldRect.midX, y: shieldRect.maxY),
            end: CGPoint(x: shieldRect.midX, y: shieldRect.minY),
            options: []
        )
    }
    cg.restoreGState()

    // Punch keyhole cutout
    cg.saveGState()
    cg.setBlendMode(.clear)
    let dotR = shieldW * 0.125
    let dotCenter = CGPoint(x: shieldRect.midX, y: shieldRect.midY + shieldH * 0.07)
    let dotRect = CGRect(
        x: dotCenter.x - dotR,
        y: dotCenter.y - dotR,
        width: dotR * 2,
        height: dotR * 2
    )
    cg.fillEllipse(in: dotRect)

    let stemW = max(1.6, dotR * 1.05)
    let stemH = shieldH * 0.21
    let stemRect = CGRect(
        x: dotCenter.x - stemW * 0.5,
        y: dotCenter.y - stemH,
        width: stemW,
        height: stemH
    )
    let stemPath = CGPath(roundedRect: stemRect, cornerWidth: stemW * 0.45, cornerHeight: stemW * 0.45, transform: nil)
    cg.addPath(stemPath)
    cg.fillPath()
    cg.restoreGState()
    cg.endTransparencyLayer()

    // Subtle inner bevel highlight along squircle edge
    let bevelInset = max(0.75, s * 0.008)
    let innerRect = tileRect.insetBy(dx: bevelInset, dy: bevelInset)
    let innerSquircle = continuousSquircle(in: innerRect, cornerRadius: innerRect.width * 0.2237)
    cg.addPath(innerSquircle)
    cg.setStrokeColor(rgba(0xFFFFFF, alpha: 0.26).cgColor)
    cg.setLineWidth(max(1.0, s * 0.012))
    cg.strokePath()

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let tempDir = fm.temporaryDirectory.appendingPathComponent("VPNIcon-\(UUID().uuidString)")
let iconsetURL = tempDir.appendingPathComponent("AppIcon.iconset")
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tempDir) }

let sizes: [(name: String, px: Int)] = [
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

for item in sizes {
    let rep = renderAppIcon(size: item.px)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to render \(item.name)\n", stderr)
        exit(1)
    }
    try png.write(to: iconsetURL.appendingPathComponent(item.name))
}

let outIcnsURL = URL(fileURLWithPath: outputIcnsPath)
try fm.createDirectory(at: outIcnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconsetURL.path, "-o", outIcnsURL.path]
try iconutil.run()
iconutil.waitUntilExit()

if iconutil.terminationStatus != 0 {
    fputs("iconutil failed with status \(iconutil.terminationStatus)\n", stderr)
    exit(1)
}
print("Generated \(outIcnsURL.path)")
