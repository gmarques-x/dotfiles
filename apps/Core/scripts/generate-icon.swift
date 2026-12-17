#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates a native macOS-style Core AppIcon.icns with a slate-indigo gradient squircle
// and a crisp white 2x2 window-layout & command-center geometric emblem.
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
    cg.setFillColor(rgba(0x1E2634).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Clipped squircle body with macOS slate-indigo vertical gradient (#3B4C66 -> #1E2634)
    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    if let grad = CGGradient(
        colorsSpace: cs,
        colors: [rgba(0x3B4C66).cgColor, rgba(0x1E2634).cgColor] as CFArray,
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
        colors: [rgba(0xFFFFFF, alpha: 0.14).cgColor, rgba(0xFFFFFF, alpha: 0.0).cgColor] as CFArray,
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

    // Translucent outer command-center housing framing the 2x2 window layout grid
    let frameSize = tileRect.width * 0.58
    let frameRect = CGRect(
        x: tileRect.midX - frameSize * 0.5,
        y: tileRect.midY - frameSize * 0.5,
        width: frameSize,
        height: frameSize
    )
    let framePath = continuousSquircle(in: frameRect, cornerRadius: frameSize * 0.21)
    cg.addPath(framePath)
    cg.setFillColor(rgba(0xFFFFFF, alpha: 0.12).cgColor)
    cg.fillPath()

    cg.addPath(framePath)
    cg.setStrokeColor(rgba(0xFFFFFF, alpha: 0.24).cgColor)
    cg.setLineWidth(max(1.0, s * 0.011))
    cg.strokePath()

    // Crisp white 2x2 window-layout & command-center geometric emblem
    let cellSize = tileRect.width * 0.195
    let cellGap = tileRect.width * 0.06
    let gridSpan = cellSize * 2.0 + cellGap
    let gridOriginX = tileRect.midX - gridSpan * 0.5
    let gridOriginY = tileRect.midY - gridSpan * 0.5
    let cellRadius = cellSize * 0.22

    for row in 0..<2 {
        for col in 0..<2 {
            let cellRect = CGRect(
                x: gridOriginX + CGFloat(col) * (cellSize + cellGap),
                y: gridOriginY + CGFloat(row) * (cellSize + cellGap),
                width: cellSize,
                height: cellSize
            )
            let cellPath = continuousSquircle(in: cellRect, cornerRadius: cellRadius)
            let isTopLeft = (row == 1 && col == 0)

            // Soft drop shadow beneath each pane
            cg.saveGState()
            cg.setShadow(
                offset: CGSize(width: 0, height: -s * 0.010),
                blur: s * 0.022,
                color: rgba(0x0E1520, alpha: 0.42).cgColor
            )
            cg.addPath(cellPath)
            cg.setFillColor(rgba(0xFFFFFF).cgColor)
            cg.fillPath()
            cg.restoreGState()

            // Crisp white gradient fill (top-left primary pane bright white, companion panes soft frost)
            cg.saveGState()
            cg.addPath(cellPath)
            cg.clip()

            let topColor = isTopLeft ? rgba(0xFFFFFF) : rgba(0xF6F8FC, alpha: 0.94)
            let bottomColor = isTopLeft ? rgba(0xE8EEF7) : rgba(0xDCE4F0, alpha: 0.90)
            if let cellGrad = CGGradient(
                colorsSpace: cs,
                colors: [topColor.cgColor, bottomColor.cgColor] as CFArray,
                locations: [0.0, 1.0]
            ) {
                cg.drawLinearGradient(
                    cellGrad,
                    start: CGPoint(x: cellRect.midX, y: cellRect.maxY),
                    end: CGPoint(x: cellRect.midX, y: cellRect.minY),
                    options: []
                )
            }
            cg.restoreGState()
        }
    }

    // Subtle inner bevel highlight along squircle edge
    let bevelInset = max(0.75, s * 0.008)
    let innerRect = tileRect.insetBy(dx: bevelInset, dy: bevelInset)
    let innerSquircle = continuousSquircle(in: innerRect, cornerRadius: innerRect.width * 0.2237)
    cg.addPath(innerSquircle)
    cg.setStrokeColor(rgba(0xFFFFFF, alpha: 0.24).cgColor)
    cg.setLineWidth(max(1.0, s * 0.012))
    cg.strokePath()

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let tempDir = fm.temporaryDirectory.appendingPathComponent("CoreIcon-\(UUID().uuidString)")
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
