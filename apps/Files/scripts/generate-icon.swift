#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates a native macOS-style Files AppIcon.icns with an emerald-teal squircle,
// layered white folder silhouette, and subtle 2x2 split-pane grid cutout.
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

func folderPath(in rect: CGRect, tabHeight: CGFloat, cornerRadius: CGFloat) -> CGPath {
    let minX = rect.minX, maxX = rect.maxX
    let minY = rect.minY, maxY = rect.maxY
    let tabEndX = minX + rect.width * 0.36
    let slopeEndX = minX + rect.width * 0.45
    let bodyTopY = maxY - tabHeight
    let r = min(cornerRadius, rect.height * 0.14)

    let p = CGMutablePath()
    p.move(to: CGPoint(x: minX + r, y: minY))
    p.addLine(to: CGPoint(x: maxX - r, y: minY))
    p.addQuadCurve(to: CGPoint(x: maxX, y: minY + r), control: CGPoint(x: maxX, y: minY))
    p.addLine(to: CGPoint(x: maxX, y: bodyTopY - r))
    p.addQuadCurve(to: CGPoint(x: maxX - r, y: bodyTopY), control: CGPoint(x: maxX, y: bodyTopY))
    p.addLine(to: CGPoint(x: slopeEndX, y: bodyTopY))
    p.addLine(to: CGPoint(x: tabEndX, y: maxY))
    p.addLine(to: CGPoint(x: minX + r, y: maxY))
    p.addQuadCurve(to: CGPoint(x: minX, y: maxY - r), control: CGPoint(x: minX, y: maxY))
    p.addLine(to: CGPoint(x: minX, y: minY + r))
    p.addQuadCurve(to: CGPoint(x: minX + r, y: minY), control: CGPoint(x: minX, y: minY))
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

    // Drop shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.015),
        blur: s * 0.03,
        color: NSColor.black.withAlphaComponent(0.32).cgColor
    )
    cg.addPath(squircle)
    cg.setFillColor(rgba(0x1E5F53).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Squircle gradient body (Everforest-inspired emerald -> deep pine teal)
    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    if let grad = CGGradient(
        colorsSpace: cs,
        colors: [rgba(0x6BA88E).cgColor, rgba(0x214C46).cgColor] as CFArray,
        locations: [0.0, 1.0]
    ) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: tileRect.midX, y: tileRect.maxY),
            end: CGPoint(x: tileRect.midX, y: tileRect.minY),
            options: []
        )
    }

    // Soft top radial sheen
    if let sheen = CGGradient(
        colorsSpace: cs,
        colors: [rgba(0xFFFFFF, alpha: 0.18).cgColor, rgba(0xFFFFFF, alpha: 0.0).cgColor] as CFArray,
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

    // Back translucent folder tab layer
    let folderW = tileRect.width * 0.62
    let folderH = tileRect.height * 0.48
    let backRect = CGRect(
        x: tileRect.midX - folderW * 0.5,
        y: tileRect.midY - folderH * 0.46,
        width: folderW,
        height: folderH
    )
    cg.addPath(folderPath(in: backRect, tabHeight: folderH * 0.18, cornerRadius: s * 0.04))
    cg.setFillColor(rgba(0xFFFFFF, alpha: 0.30).cgColor)
    cg.fillPath()

    // Foreground crisp folder card with subtle 2x2 split-pane grid cutout
    let frontH = folderH * 0.80
    let frontRect = CGRect(
        x: backRect.minX,
        y: backRect.minY - folderH * 0.04,
        width: folderW,
        height: frontH
    )
    let frontCard = CGPath(
        roundedRect: frontRect,
        cornerWidth: s * 0.04,
        cornerHeight: s * 0.04,
        transform: nil
    )

    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.012),
        blur: s * 0.025,
        color: rgba(0x0E2B27, alpha: 0.35).cgColor
    )
    cg.addPath(frontCard)
    cg.setFillColor(rgba(0xFFFFFF).cgColor)
    cg.fillPath()
    cg.restoreGState()

    cg.beginTransparencyLayer(auxiliaryInfo: nil)
    cg.saveGState()
    cg.addPath(frontCard)
    cg.clip()
    if let cardGrad = CGGradient(
        colorsSpace: cs,
        colors: [rgba(0xFFFFFF).cgColor, rgba(0xE8F3EF).cgColor] as CFArray,
        locations: [0.0, 1.0]
    ) {
        cg.drawLinearGradient(
            cardGrad,
            start: CGPoint(x: frontRect.midX, y: frontRect.maxY),
            end: CGPoint(x: frontRect.midX, y: frontRect.minY),
            options: []
        )
    }
    cg.restoreGState()

    // Punch subtle 2x2 quad-pane grid cutout inside the folder
    cg.saveGState()
    cg.setBlendMode(.clear)
    let gridPadX = frontRect.width * 0.14
    let gridPadY = frontRect.height * 0.18
    let gap = max(2.0, s * 0.026)
    let cellW = (frontRect.width - 2 * gridPadX - gap) / 2.0
    let cellH = (frontRect.height - 2 * gridPadY - gap) / 2.0
    let cellR = max(1.5, s * 0.018)

    for row in 0..<2 {
        for col in 0..<2 {
            let cellRect = CGRect(
                x: frontRect.minX + gridPadX + CGFloat(col) * (cellW + gap),
                y: frontRect.minY + gridPadY + CGFloat(row) * (cellH + gap),
                width: cellW,
                height: cellH
            )
            cg.addPath(CGPath(roundedRect: cellRect, cornerWidth: cellR, cornerHeight: cellR, transform: nil))
            cg.fillPath()
        }
    }
    cg.restoreGState()
    cg.endTransparencyLayer()

    // Subtle inner bevel along squircle edge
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

let tempDir = fm.temporaryDirectory.appendingPathComponent("FilesIcon-\(UUID().uuidString)")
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
